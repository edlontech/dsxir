defmodule Dsxir.Predictor.RLM do
  @moduledoc """
  Recursive Language Model predictor, ported from DSPy 3.5 (`dspy.RLM`).

  Instead of putting long inputs into the prompt, RLM binds every input field
  as a variable in a sandboxed Elixir REPL (a `Dune` session that keeps state
  across steps). The root LM sees only a description of each variable (name,
  type, size, a size-limited preview) and the output of its own code. It
  explores the data over several steps, can call a sub-LM on pieces of it, and
  ends by submitting the outputs.

  ## Declaration

      predictor :answer, Dsxir.Predictor.RLM, signature: BookQA

      call(prog, :answer, %{context: book_text, query: "Who betrays the captain?"},
        sub_lm: {Dsxir.LM.ReqLLM, model: "openai:gpt-4o-mini"},
        max_iters: 15
      )

  ## Helpers available to the sandboxed code

    * `RLM.llm_query(prompt)` - sends a string to the sub-LM, returns its text.
    * `RLM.llm_query_batched(prompts)` - sends a list of prompts (at most 8 in
      flight), returns the texts in order; a failed prompt yields `"[ERROR] ..."`.
    * `RLM.submit(%{output: value, ...})` - records the final outputs (atom or
      string keys). The run ends after the step that submitted, if the outputs
      are valid for the signature; otherwise the error is shown and the loop
      continues.
    * `RLM.tool(name, args)` - calls one of the `:tools`.

  ## Options (call time)

    * `:sub_lm` (default: the caller's LM) - `{impl, config}` used by
      `llm_query`. The caller's `Dsxir.context/2` settings apply either way.
    * `:tools` (default `[]`) - `Dsxir.Primitives.Tool`s callable via `RLM.tool/2`.
    * `:max_iters` (default 20) - maximum steps before the extract fallback.
    * `:max_llm_calls` (default 50) - sub-LM calls allowed per run.
    * `:max_output_chars` (default 10_000) - each step's output is cut to this.
    * `:trace_name` (default `:rlm`) - name the inner steps are traced under.
    * Sandbox limits per step: `:exec_timeout` (default 120_000 ms, which must
      cover the step's sub-LM calls), `:max_heap_size` (10_000_000 words),
      `:max_reductions` (200_000_000), `:atom_pool_size` (5_000).

  `:stream` and `:listen` are not passed to the inner steps.

  Returns the signature's outputs plus `:trajectory`, a list of
  `%{reasoning, code, output}` maps, one per step. When `:max_iters` runs out
  without a valid submission, an extract step produces the outputs from the
  trajectory.

  The inner action and extract steps run with an empty `Dsxir.Program.State`:
  demos of the outer predictor carry full inputs and would put the long
  context back into the prompt. Optimizers can't tune RLM's inner steps yet.

  ## Differences from DSPy

    * The model writes Elixir (run by Dune), not Python.
    * `RLM.submit/1` takes a map and does not stop the step; the rest of the
      step runs, and the last submission wins.
    * The value of each step's last expression is shown, as in iex.
    * Not ported: sub-agents inside the sandbox, pluggable interpreters, media
      in `llm_query`, multi-turn `history` and `history_processor`, async.
  """

  @behaviour Dsxir.Predictor

  alias Dsxir.Predictor.CodeExec.Sandbox
  alias Dsxir.Predictor.Predict
  alias Dsxir.Predictor.RLM.Bridge
  alias Dsxir.Predictor.RLM.Format
  alias Dsxir.Predictor.RLM.Signatures
  alias Dsxir.Settings
  alias Dsxir.Signature.Runtime
  alias Dsxir.Telemetry
  alias Dsxir.Trace

  @defaults [
    max_iters: 20,
    max_llm_calls: 50,
    max_output_chars: 10_000,
    trace_name: :rlm,
    tools: [],
    sub_lm: nil,
    exec_timeout: 120_000,
    max_heap_size: 10_000_000,
    max_reductions: 200_000_000,
    atom_pool_size: 5_000
  ]

  @sandbox_keys [:exec_timeout, :max_heap_size, :max_reductions, :atom_pool_size]
  @dropped_for_steps Keyword.keys(@defaults) ++ [:stream, :listen]

  @fenced_code ~r/```[a-zA-Z]*[ \t]*\r?\n(.*?)```/s

  @impl Dsxir.Predictor
  def augmented_outputs(_signature), do: [:trajectory]

  @impl Dsxir.Predictor
  def runtime_opts, do: [:max_iters, :max_llm_calls, :max_output_chars]

  @impl Dsxir.Predictor
  def forward(%Dsxir.Program.State{} = pstate, signature, inputs, opts) do
    opts = Keyword.merge(@defaults, opts)
    names = Enum.map(Runtime.inputs(signature), & &1.name)
    bindings = Enum.map(names, &{&1, Map.fetch!(inputs, &1)})

    token =
      Bridge.open(%{
        snapshot: Settings.snapshot(),
        sub_lm: opts[:sub_lm],
        max_llm_calls: opts[:max_llm_calls],
        tools: opts[:tools]
      })

    try do
      sandbox_opts = sandbox_opts(opts)

      {{:ok, _}, session} =
        Sandbox.eval_in(Sandbox.new_session(bindings), Bridge.prelude(token), sandbox_opts)

      ctx = %{
        signature: signature,
        token: token,
        opts: opts,
        sandbox_opts: sandbox_opts,
        info: Format.variables_info(inputs, names),
        action: Signatures.action(signature, opts)
      }

      case Enum.reduce_while(1..opts[:max_iters]//1, {session, []}, &step(ctx, &1, &2)) do
        {:submitted, outputs, trajectory} -> {pstate, prediction(outputs, trajectory)}
        {_session, trajectory} -> {pstate, prediction(extract(ctx, trajectory), trajectory)}
      end
    after
      Bridge.close(token)
    end
  end

  defp step(ctx, i, {session, trajectory}) do
    step_inputs = %{
      variables_info: ctx.info,
      repl_history: Format.history(trajectory),
      iteration: "#{i}/#{ctx.opts[:max_iters]}"
    }

    {_, action} =
      Predict.forward(%Dsxir.Program.State{}, ctx.action, step_inputs, step_opts(ctx, :action))

    Trace.record({ctx.opts[:trace_name], step_inputs, action, []})

    code = extract_code(action.fields[:code])
    start = System.monotonic_time()
    {result, session} = Sandbox.eval_in(session, code, ctx.sandbox_opts)
    emit_attempt(i, result, start)

    entry = %{
      reasoning: to_string(action.fields[:reasoning]),
      code: code,
      output: Format.step_output(result, ctx.opts[:max_output_chars])
    }

    case Bridge.take_submission(ctx.token) do
      :none ->
        {:cont, {session, trajectory ++ [entry]}}

      {:ok, raw} ->
        case validate_submission(ctx.signature, raw) do
          {:ok, outputs} ->
            {:halt, {:submitted, outputs, trajectory ++ [append(entry, "SUBMITTED")]}}

          {:error, message} ->
            line =
              "[Error] SUBMIT: " <> Format.truncate(message, ctx.opts[:max_output_chars])

            {:cont, {session, trajectory ++ [append(entry, line)]}}
        end
    end
  end

  defp append(entry, line), do: %{entry | output: entry.output <> "\n" <> line}

  defp extract(ctx, trajectory) do
    step_inputs = %{variables_info: ctx.info, repl_history: Format.history(trajectory)}

    {_, pred} =
      Predict.forward(
        %Dsxir.Program.State{},
        Signatures.extract(ctx.signature),
        step_inputs,
        step_opts(ctx, :extract)
      )

    Trace.record({ctx.opts[:trace_name], step_inputs, pred, []})

    Map.new(Runtime.outputs(ctx.signature), fn f -> {f.name, pred.fields[f.name]} end)
  end

  defp prediction(outputs, trajectory),
    do: Dsxir.Prediction.new(Map.put(outputs, :trajectory, trajectory))

  defp validate_submission(signature, raw)
       when (is_map(raw) and not is_struct(raw)) or is_list(raw) do
    if named_pairs?(raw), do: check_names(signature, raw), else: not_named(raw)
  end

  defp validate_submission(_signature, raw), do: not_named(raw)

  defp not_named(raw) do
    {:error,
     "expected a map keyed by output name, got: " <>
       inspect(raw, limit: 10, printable_limit: 200)}
  end

  defp named_pairs?(raw) when is_list(raw),
    do: not List.improper?(raw) and Enum.all?(raw, &named_pair?/1)

  defp named_pairs?(raw), do: Enum.all?(raw, &named_pair?/1)

  defp named_pair?({key, _value}) when is_atom(key) or is_binary(key), do: true
  defp named_pair?(_), do: false

  defp check_names(signature, raw) do
    fields = Runtime.outputs(signature)
    names = Enum.map(fields, &Atom.to_string(&1.name))
    by_name = Map.new(raw, fn {k, v} -> {to_string(k), v} end)
    unknown = Map.keys(by_name) -- names
    missing = names -- Map.keys(by_name)

    cond do
      unknown != [] ->
        {:error, "unknown outputs #{inspect(unknown)}; expected #{inspect(names)}"}

      missing != [] ->
        {:error,
         "missing outputs #{inspect(missing)}; call RLM.submit(%{...}) with #{inspect(names)}"}

      true ->
        parse_fields(fields, by_name)
    end
  end

  defp parse_fields(fields, by_name) do
    Enum.reduce_while(fields, {:ok, %{}}, fn f, {:ok, acc} ->
      case Zoi.parse(f.zoi, Map.fetch!(by_name, Atom.to_string(f.name))) do
        {:ok, value} -> {:cont, {:ok, Map.put(acc, f.name, value)}}
        {:error, errors} -> {:halt, {:error, "#{f.name}: #{inspect(errors)}"}}
      end
    end)
  end

  defp extract_code(raw) when is_binary(raw) do
    case Regex.run(@fenced_code, raw, capture: :all_but_first) do
      [code] -> String.trim(code)
      nil -> String.trim(raw)
    end
  end

  defp extract_code(_), do: ""

  defp sandbox_opts(opts) do
    Keyword.put(Keyword.take(opts, @sandbox_keys), :allowlist, Dsxir.Predictor.RLM.Allowlist)
  end

  defp step_opts(ctx, suffix) do
    ctx.opts
    |> Keyword.drop(@dropped_for_steps)
    |> Keyword.put(:path, [ctx.opts[:trace_name], suffix])
  end

  defp emit_attempt(i, result, start) do
    {ok?, failure_type} =
      case result do
        {:ok, _} -> {true, nil}
        {:error, %{type: type}} -> {false, type}
      end

    Telemetry.emit(
      Telemetry.predictor_code_exec_attempt(),
      %{
        iter: i,
        duration_ms:
          System.convert_time_unit(System.monotonic_time() - start, :native, :millisecond)
      },
      Map.merge(Settings.resolve(:metadata, %{}), %{
        predictor: :rlm,
        exec_type: :rlm,
        ok?: ok?,
        failure_type: failure_type
      })
    )
  end
end
