defmodule Dsxir.Predictor.RLM.Bridge do
  @moduledoc """
  The only path from `Dsxir.Predictor.RLM`'s sandboxed code back to the host.

  `open/1` stores one RLM call's state in the public ETS table
  `:dsxir_rlm_calls` under a random token: the caller's `Dsxir.Settings`
  snapshot, the optional `:sub_lm`, the sub-LM call budget, and the user's
  tools (registered with `Dsxir.Predictor.CodeExec.ToolBridge`). `prelude/1`
  returns the source of a helper module `RLM` with the token written in, which
  RLM evaluates in the sandbox session before the first step. Sandboxed code
  then calls `RLM.llm_query/1`, `RLM.llm_query_batched/1`, `RLM.submit/1` and
  `RLM.tool/2`, which call the matching functions here.
  `Dsxir.Predictor.RLM.Allowlist` permits exactly those four functions.

  Sub-LM calls run in tasks under `Dsxir.TaskSupervisor`, outside the sandbox
  process, so they don't count against its heap and reduction limits. The
  sandbox's wall-clock timeout still applies, and the tasks are linked, so a
  timed-out step kills its in-flight calls. Tasks never crash: every raise,
  throw or exit becomes an error result. Each task replays the settings
  snapshot (the sandbox process doesn't inherit the caller's process
  dictionary) and emits `[:dsxir, :predictor, :stop]` with the call's cost, so
  `Dsxir.Cost.track/1` and `Dsxir.History` see sub-LM calls.

  Callers must `close/1` every token they open. The bridge also monitors the
  opening process and closes its tokens if it dies first (for example when
  `Dsxir.Predictor.Parallel` kills a timed-out worker, which skips `after`).

  Like `ToolBridge`, the table is public and each call's state is reachable
  only with its unguessable token. The stored snapshot may carry per-request
  credentials.
  """

  use GenServer

  alias Dsxir.Predictor.CodeExec.ToolBridge
  alias Dsxir.Settings
  alias Dsxir.Telemetry

  @table :dsxir_rlm_calls
  @batch_concurrency 8

  @type config :: %{
          snapshot: %{globals: map(), stack: [map()]},
          sub_lm: nil | {module(), keyword()},
          max_llm_calls: pos_integer(),
          tools: [Dsxir.Primitives.Tool.t()]
        }

  @doc "Start the table owner as a named singleton."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl GenServer
  def init(_opts) do
    ensure_table()
    {:ok, %{refs: %{}, tokens: %{}}}
  end

  @doc """
  Stores the state of one RLM call and returns its token. The bridge process
  does the registration and starts monitoring the caller in one step, so the
  state is cleaned up even if the caller dies during or after this call.
  """
  @spec open(config()) :: String.t()
  def open(config), do: GenServer.call(__MODULE__, {:open, self(), config})

  @doc "Source of the `RLM` helper module for the call identified by `token`."
  @spec prelude(String.t()) :: String.t()
  def prelude(token) do
    """
    defmodule RLM do
      def llm_query(prompt), do: Dsxir.Predictor.RLM.Bridge.llm_query("#{token}", prompt)
      def llm_query_batched(prompts), do: Dsxir.Predictor.RLM.Bridge.llm_query_batched("#{token}", prompts)
      def submit(outputs), do: Dsxir.Predictor.RLM.Bridge.submit("#{token}", outputs)
      def tool(name, args), do: Dsxir.Predictor.RLM.Bridge.tool("#{token}", name, args)
    end
    """
  end

  @doc "Removes and returns the latest submission, or `:none`."
  @spec take_submission(String.t()) :: {:ok, term()} | :none
  def take_submission(token) do
    case :ets.take(@table, {token, :submit}) do
      [{_, outputs}] -> {:ok, outputs}
      [] -> :none
    end
  end

  @doc "Deletes everything stored for `token` and stops watching its opener."
  @spec close(String.t()) :: :ok
  def close(token), do: GenServer.call(__MODULE__, {:close, token})

  defp delete(token) do
    ensure_table()

    case :ets.lookup(@table, token) do
      [{^token, %{tools_token: tools_token}}] when is_binary(tools_token) ->
        ToolBridge.cleanup(tools_token)

      _ ->
        :ok
    end

    Enum.each([token, {token, :calls}, {token, :submit}], &:ets.delete(@table, &1))
  end

  @impl GenServer
  def handle_call({:open, pid, config}, _from, state) do
    %{snapshot: snapshot, sub_lm: sub_lm, max_llm_calls: max, tools: tools} = config
    token = Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)

    tools_token =
      case tools do
        [] -> nil
        tools -> tools |> ToolBridge.build() |> elem(0)
      end

    entry = %{snapshot: snapshot, sub_lm: sub_lm, max_llm_calls: max, tools_token: tools_token}
    :ets.insert(@table, [{token, entry}, {{token, :calls}, 0}])
    ref = Process.monitor(pid)

    {:reply, token,
     %{refs: Map.put(state.refs, ref, token), tokens: Map.put(state.tokens, token, ref)}}
  end

  def handle_call({:close, token}, _from, state) do
    delete(token)

    case Map.pop(state.tokens, token) do
      {nil, _} ->
        {:reply, :ok, state}

      {ref, tokens} ->
        Process.demonitor(ref, [:flush])
        {:reply, :ok, %{refs: Map.delete(state.refs, ref), tokens: tokens}}
    end
  end

  @impl GenServer
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.pop(state.refs, ref) do
      {nil, _} ->
        {:noreply, state}

      {token, refs} ->
        delete(token)
        {:noreply, %{refs: refs, tokens: Map.delete(state.tokens, token)}}
    end
  end

  @doc false
  def cleanup_all do
    ensure_table()

    @table
    |> :ets.match({:"$1", %{}})
    |> Enum.each(fn [token] -> close(token) end)

    :ets.delete_all_objects(@table)
    :ok
  end

  @doc """
  Sends `prompt` to the sub-LM (or the caller's LM) and returns its text.
  Raises when the budget is used up or the call fails.
  """
  @spec llm_query(String.t(), String.t()) :: String.t()
  def llm_query(token, prompt) when is_binary(prompt) and prompt != "" do
    entry = fetch!(token)
    reserve!(token, entry.max_llm_calls, 1)
    task = Task.Supervisor.async(Dsxir.TaskSupervisor, fn -> query(entry, prompt) end)

    case Task.await(task, :infinity) do
      {:ok, text} -> text
      {:error, message} -> raise RuntimeError, "llm_query failed: " <> message
    end
  end

  @doc """
  Sends each prompt to the sub-LM, at most #{@batch_concurrency} at a time, and
  returns the texts in order. A failed prompt yields `"[ERROR] <message>"`.
  """
  @spec llm_query_batched(String.t(), [String.t()]) :: [String.t()]
  def llm_query_batched(_token, []), do: []

  def llm_query_batched(token, prompts) when is_list(prompts) do
    entry = fetch!(token)
    reserve!(token, entry.max_llm_calls, length(prompts))

    Dsxir.TaskSupervisor
    |> Task.Supervisor.async_stream(prompts, &query(entry, &1),
      max_concurrency: @batch_concurrency,
      ordered: true,
      timeout: :infinity
    )
    |> Enum.map(fn
      {:ok, {:ok, text}} -> text
      {:ok, {:error, message}} -> "[ERROR] " <> message
    end)
  end

  @doc "Stores `outputs` as the call's latest submission."
  @spec submit(String.t(), map() | keyword()) :: :ok
  def submit(token, outputs) do
    _ = fetch!(token)
    :ets.insert(@table, {{token, :submit}, outputs})
    :ok
  end

  @doc "Runs one of the call's tools through `ToolBridge.call/3`, under the caller's settings."
  @spec tool(String.t(), String.t(), map()) :: String.t()
  def tool(token, name, args) do
    case fetch!(token) do
      %{tools_token: nil} ->
        "Unknown tool: #{name}"

      %{tools_token: tools_token, snapshot: snapshot} ->
        Settings.run(snapshot, fn -> ToolBridge.call(tools_token, name, args) end)
    end
  end

  defp query(entry, prompt) do
    Settings.run(entry.snapshot, fn -> with_sub_lm(entry.sub_lm, fn -> generate(prompt) end) end)
  rescue
    e -> {:error, Exception.message(e)}
  catch
    kind, reason -> {:error, Exception.format_banner(kind, reason)}
  end

  defp with_sub_lm(nil, fun), do: fun.()
  defp with_sub_lm(sub_lm, fun), do: Settings.context([lm: sub_lm], fun)

  defp generate(prompt) do
    start = System.monotonic_time()

    case Dsxir.LM.generate_text([%{role: :user, content: prompt}], []) do
      {:ok, text, cost} ->
        emit_stop(cost, start)
        {:ok, text}

      {:error, err} ->
        {:error, error_message(err)}
    end
  end

  defp error_message(err) when is_exception(err), do: Exception.message(err)
  defp error_message(err), do: inspect(err)

  defp emit_stop(%Dsxir.Cost{} = cost, start) do
    Telemetry.emit(
      Telemetry.predictor_stop(),
      Map.put(Dsxir.Cost.to_measurements(cost), :duration, System.monotonic_time() - start),
      Map.merge(Settings.resolve(:metadata, %{}), %{
        predictor: Dsxir.Predictor.RLM,
        signature: :llm_query,
        adapter: nil,
        prediction: nil,
        error_class: nil,
        cost: cost,
        _cost_scope: Settings.resolve(:_cost_scope, [])
      })
    )
  end

  defp emit_stop(_cost, _start), do: :ok

  defp reserve!(token, limit, n) do
    used = :ets.update_counter(@table, {token, :calls}, {2, n})

    if used > limit do
      :ets.update_counter(@table, {token, :calls}, {2, -n})

      raise RuntimeError,
            "LLM call limit exceeded: #{used - n} + #{n} > #{limit}. " <>
              "Use Elixir code for aggregation instead of more LLM calls."
    end
  end

  defp fetch!(token) do
    case :ets.lookup(@table, token) do
      [{^token, entry}] -> entry
      [] -> raise ArgumentError, "unknown or closed RLM call"
    end
  end

  defp ensure_table do
    case :ets.whereis(@table) do
      :undefined -> :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
      _ref -> :ok
    end
  rescue
    ArgumentError -> :ok
  end
end
