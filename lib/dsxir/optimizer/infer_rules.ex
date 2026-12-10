defmodule Dsxir.Optimizer.InferRules do
  @moduledoc """
  Induces natural-language rules from training examples and appends them to
  each predictor's instruction. Port of DSPy's `InferRules`.

  1. Without `:valset`, the trainset is split in half: the first half feeds
     the demos and the rules, the second half scores candidates.
  2. `Dsxir.Optimizer.BootstrapFewShot` runs once on the first half. Every
     candidate starts from its demos.
  3. Each of `:num_candidates` candidates asks the configured LM, once per
     predictor, for `:num_rules` rules induced from the first-half examples
     (each row reduced to that predictor's input and output fields). The call
     is a `Dsxir.Predictor.ChainOfThought` at temperature `1.0` with
     `_dsxir_nonce: {:infer_rules, candidate, predictor}`, so candidates get
     different rules and reruns hit the LM cache.
  4. The rules are appended to the predictor's instruction:

         <instruction>

         Please adhere to the following rules when making your prediction:
         <rules>

  5. Each candidate is scored with `Dsxir.Evaluate` on the valset. The best
     one is returned; ties keep the earliest.

  When the rules prompt exceeds the LM context window, the last example is
  dropped and the call retried, down to a single example.

  Rules come from trainset rows, so a predictor whose fields are not in the
  examples (an intermediate step of a multi-predictor program) gets rules
  induced from partial or empty rows, as in DSPy.

  ## Options

    * `:num_candidates` (default `10`) - candidate programs to build and score.
      Must be `>= 1`.
    * `:num_rules` (default `10`) - rules requested per predictor.
    * `:valset` (default: the second half of the trainset) - scoring examples.
      When given, the whole trainset feeds the demos and the rules.
    * `:num_threads` (default `System.schedulers_online/0`) - eval fan-out.
    * `:max_bootstrapped_demos`, `:max_labeled_demos`, `:max_rounds`,
      `:threshold`, `:max_errors` - forwarded to `BootstrapFewShot` (its
      defaults apply when absent).

  Rules are induced with the configured task LM. DSPy's `teacher_settings`
  (a separate LM for the rules) is not ported.

  Scores use the `Dsxir.EvaluationResult` scale (`0.0..100.0`).

  ## Returned stats

      %{
        best_candidate: non_neg_integer(),
        best_score: float(),
        candidates: [
          %{
            candidate: non_neg_integer(),
            score: float(),
            eval_errors: non_neg_integer(),
            rules: %{atom() => String.t()},
            program: Dsxir.Program.t()
          }
        ]
      }

  `candidates` is sorted by score, best first. `eval_errors` counts the valset
  rows that failed while scoring the candidate (each scores `0.0`).

  ## Errors

  A failed bootstrap, or a failed rules call (including a context-window error
  with a single example), makes `compile/4` return that error. In session mode
  a failed rules call becomes a `status: :error` trial.

  ## Session mode

  `Dsxir.OptimizerSession.compile(InferRules, ...)` runs the bootstrap in
  `init_session/4` and one candidate per `step/6`, halting with
  `:candidates_exhausted`. Each trial's `stats` carries `:candidate` and, when
  scored, `:eval_errors`.
  """

  @behaviour Dsxir.Optimizer

  alias Dsxir.Errors
  alias Dsxir.Optimizer.BootstrapFewShot
  alias Dsxir.Optimizer.COPRO.Evaluator
  alias Dsxir.Optimizer.InferRules.Sampler
  alias Dsxir.Predictor.ChainOfThought
  alias Dsxir.Program
  alias Dsxir.Settings
  alias Dsxir.Signature.Runtime, as: SignatureRuntime
  alias Dsxir.Telemetry

  @default_num_candidates 10
  @default_num_rules 10
  @rules_header "Please adhere to the following rules when making your prediction:\n"

  defmodule RulesInduction do
    @moduledoc false
    use Dsxir.Signature

    signature do
      input(:examples_text, :string, desc: "Text containing examples")
      output :natural_language_rules, :string, desc: "Induced natural language rules"
    end
  end

  @impl Dsxir.Optimizer
  def compile(%Program{} = student, trainset, metric, opts)
      when is_list(trainset) and is_function(metric, 3) and is_list(opts) do
    start = System.monotonic_time()
    meta = %{optimizer: __MODULE__, trainset_size: length(trainset), error_class: nil}
    Telemetry.emit(Telemetry.optimizer_start(), %{system_time: System.system_time()}, meta)

    with {:ok, sampler, planned} <- init_session(student, trainset, metric, opts),
         {:ok, candidates} <- run_all(sampler, planned, student, trainset, metric, config(opts)) do
      best = Enum.max_by(candidates, & &1.score)

      Telemetry.emit(
        Telemetry.optimizer_stop(),
        %{duration: System.monotonic_time() - start, score: best.score},
        meta
      )

      stats = %{
        best_candidate: best.candidate,
        best_score: best.score,
        candidates: Enum.sort_by(candidates, & &1.score, :desc)
      }

      {:ok, best.program, stats}
    else
      {:error, err} ->
        Telemetry.emit(
          Telemetry.optimizer_stop(),
          %{duration: System.monotonic_time() - start, score: nil},
          %{meta | error_class: Errors.class_of(err)}
        )

        {:error, err}
    end
  end

  defp run_all(sampler, planned, student, trainset, metric, cfg) do
    0..(planned - 1)//1
    |> Enum.reduce_while({:ok, []}, fn idx, {:ok, acc} ->
      case run_candidate(sampler, idx, student, trainset, metric, cfg) do
        {:ok, candidate} -> {:cont, {:ok, [candidate | acc]}}
        err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  defp config(opts) do
    %{
      num_candidates: Keyword.get(opts, :num_candidates, @default_num_candidates),
      num_rules: Keyword.get(opts, :num_rules, @default_num_rules),
      valset: Keyword.get(opts, :valset),
      num_threads: Keyword.get(opts, :num_threads, System.schedulers_online()),
      bootstrap_opts:
        Keyword.take(opts, [
          :max_bootstrapped_demos,
          :max_labeled_demos,
          :max_rounds,
          :threshold,
          :max_errors
        ])
    }
  end

  defp split(trainset, %{valset: nil}), do: Enum.split(trainset, div(length(trainset), 2))
  defp split(trainset, %{valset: valset}), do: {trainset, valset}

  defp run_candidate(%Sampler{demos: demos}, idx, program, trainset, metric, cfg) do
    {train, val} = split(trainset, cfg)
    decls = Program.Source.predictors(program.source)

    with {:ok, rules} <- induce_all(decls, train, idx, cfg) do
      candidate = apply_candidate(program, decls, demos, rules)
      {:ok, score, errors} = Evaluator.run(candidate, val, metric, cfg)

      {:ok,
       %{
         candidate: idx,
         score: score,
         eval_errors: errors.count,
         rules: rules,
         program: stamp_metadata(candidate, trainset, score)
       }}
    end
  end

  defp induce_all(decls, train, idx, cfg) do
    Enum.reduce_while(decls, {:ok, %{}}, fn decl, {:ok, acc} ->
      rows = Enum.map(train, &row(&1, decl.signature))

      case induce(rows, {:infer_rules, idx, decl.name}, cfg) do
        {:ok, rules} -> {:cont, {:ok, Map.put(acc, decl.name, rules)}}
        err -> {:halt, err}
      end
    end)
  end

  defp induce(rows, nonce, cfg) do
    case call_rules_lm(format_examples(rows), nonce, cfg) do
      {:error, err} = error ->
        if context_window?(err) and length(rows) > 1,
          do: induce(Enum.drop(rows, -1), nonce, cfg),
          else: error

      ok ->
        ok
    end
  end

  # Predict raises Dsxir errors; turn them into data and let anything else crash.
  defp call_rules_lm(examples_text, nonce, cfg) do
    state = %Program.State{instructions_override: rules_instruction(cfg.num_rules)}

    with_rules_lm(nonce, fn ->
      {_state, %Dsxir.Prediction{fields: %{natural_language_rules: rules}}} =
        ChainOfThought.forward(state, RulesInduction, %{examples_text: examples_text}, [])

      {:ok, String.trim(rules)}
    end)
  rescue
    e -> if Errors.class_of(e) == :unknown, do: reraise(e, __STACKTRACE__), else: {:error, e}
  end

  defp with_rules_lm(nonce, fun) do
    case Settings.resolve(:lm) do
      {impl, config} when is_atom(impl) and is_list(config) ->
        lm = {impl, Keyword.merge(config, temperature: 1.0, _dsxir_nonce: nonce)}
        Settings.context([lm: lm], fun)

      _ ->
        fun.()
    end
  end

  defp context_window?(%Errors.LM.ContextWindow{}), do: true

  defp context_window?(%Errors.Adapter.FallbackExhausted{last_error: %Errors.LM.ContextWindow{}}),
    do: true

  defp context_window?(_), do: false

  defp rules_instruction(num_rules) do
    "Given a set of examples, extract a list of #{num_rules} concise and non-redundant natural " <>
      "language rules that provide clear guidance for performing the task. All rules should be " <>
      "actionable for a well-specified scope of examples of this general kind of task."
  end

  defp row(%Dsxir.Example{data: data}, signature) do
    pick = fn fields ->
      for f <- fields, Map.has_key?(data, f.name), do: {f.name, data[f.name]}
    end

    {pick.(SignatureRuntime.inputs(signature)), pick.(SignatureRuntime.outputs(signature))}
  end

  defp format_examples(rows) do
    Enum.map_join(rows, fn {inputs, outputs} ->
      "Input Fields:\n#{format_pairs(inputs)}\n\n=========\nOutput Fields:\n#{format_pairs(outputs)}\n\n"
    end)
  end

  defp format_pairs(pairs),
    do: Enum.map_join(pairs, "\n", fn {k, v} -> "#{k}: #{format_value(v)}" end)

  defp format_value(v) when is_binary(v), do: v
  defp format_value(v), do: inspect(v)

  defp apply_candidate(%Program{predictors: predictors} = program, decls, demos, rules) do
    signatures = Map.new(decls, &{&1.name, &1.signature})

    new_predictors =
      Map.new(predictors, fn {name, state} ->
        state = %{state | demos: Map.get(demos, name, state.demos)}

        case Map.fetch(rules, name) do
          {:ok, text} ->
            base = state.instructions_override || SignatureRuntime.instruction(signatures[name])
            {name, %{state | instructions_override: with_rules(base, text)}}

          :error ->
            {name, state}
        end
      end)

    %{program | predictors: new_predictors}
  end

  defp with_rules(base, rules) when base in [nil, ""], do: @rules_header <> rules
  defp with_rules(base, rules), do: base <> "\n\n" <> @rules_header <> rules

  defp stamp_metadata(%Program{} = prog, trainset, score) do
    metadata =
      prog.metadata
      |> Map.put(:compiled_with, __MODULE__)
      |> Map.put(:score, score)
      |> Map.put(:trainset_hash, trainset_hash(trainset))

    %{prog | metadata: metadata}
  end

  defp trainset_hash(trainset) do
    :crypto.hash(:sha256, :erlang.term_to_binary(trainset)) |> Base.encode16(case: :lower)
  end

  @impl Dsxir.Optimizer
  @doc """
  Prepare a resumable session: split the trainset and run the shared
  `BootstrapFewShot` pass. Plans one trial per candidate (`:num_candidates`).
  """
  @spec init_session(Program.t(), [Dsxir.Example.t()], Dsxir.Metric.t(), keyword()) ::
          {:ok, Sampler.t(), pos_integer()} | {:error, Exception.t()}
  def init_session(_student, [], _metric, _opts) do
    {:error, %Errors.Invalid.Trainset{reason: :empty, example: nil}}
  end

  def init_session(%Program{} = student, trainset, metric, opts)
      when is_list(trainset) and is_function(metric, 3) and is_list(opts) do
    cfg = config(opts)
    {train, _val} = split(trainset, cfg)

    case BootstrapFewShot.compile(student, train, metric, cfg.bootstrap_opts) do
      {:ok, %Program{predictors: predictors}, _stats} ->
        demos = Map.new(predictors, fn {name, state} -> {name, state.demos} end)
        {:ok, %Sampler{demos: demos}, cfg.num_candidates}

      err ->
        err
    end
  end

  @impl Dsxir.Optimizer
  @doc """
  Build and score candidate `trial_idx`. Halts with `:candidates_exhausted`
  once every candidate has run.
  """
  @spec step(
          Sampler.t(),
          non_neg_integer(),
          Program.t(),
          [Dsxir.Example.t()],
          Dsxir.Metric.t(),
          keyword()
        ) :: {:cont, Sampler.t(), map()} | {:halt, Sampler.t(), atom()}
  def step(%Sampler{} = sampler, trial_idx, program, trainset, metric, opts) do
    cfg = config(opts)

    if trial_idx >= cfg.num_candidates do
      {:halt, sampler, :candidates_exhausted}
    else
      start = System.monotonic_time(:millisecond)
      result = run_candidate(sampler, trial_idx, program, trainset, metric, cfg)

      base = %{
        trial_idx: trial_idx,
        candidate_id: "infer-rules-#{trial_idx}",
        duration_ms: System.monotonic_time(:millisecond) - start
      }

      {:cont, sampler, Map.merge(base, trial_fields(result, trial_idx))}
    end
  end

  defp trial_fields({:ok, candidate}, idx) do
    %{
      score: candidate.score,
      stats: %{candidate: idx, eval_errors: candidate.eval_errors},
      status: :ok,
      error: nil,
      error_class: nil,
      candidate_program: candidate.program
    }
  end

  defp trial_fields({:error, err}, idx) do
    %{
      score: nil,
      stats: %{candidate: idx},
      status: :error,
      error: err,
      error_class: Errors.class_of(err),
      candidate_program: nil
    }
  end

  @impl Dsxir.Optimizer
  @spec serialize_state(Sampler.t()) :: {:ok, binary(), 1}
  def serialize_state(%Sampler{} = sampler) do
    {:ok, :erlang.term_to_binary(sampler, [:deterministic]), 1}
  end

  @impl Dsxir.Optimizer
  @spec deserialize_state(binary(), pos_integer()) ::
          {:ok, Sampler.t()} | {:error, :version_mismatch | {:bad_sampler_shape, term()}}
  def deserialize_state(blob, 1) when is_binary(blob) do
    case :erlang.binary_to_term(blob, [:safe]) do
      %Sampler{} = sampler -> {:ok, sampler}
      other -> {:error, {:bad_sampler_shape, other}}
    end
  end

  def deserialize_state(_blob, _version), do: {:error, :version_mismatch}
end
