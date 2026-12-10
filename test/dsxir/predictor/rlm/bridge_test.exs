defmodule Dsxir.Predictor.RLM.BridgeTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Predictor.CodeExec.Sandbox
  alias Dsxir.Predictor.RLM.Bridge
  alias Dsxir.Primitives.Tool

  setup :set_mimic_from_context

  setup do
    on_exit(&Bridge.cleanup_all/0)
  end

  @root_lm {Dsxir.LM.Sycophant, [model: "root"]}
  @sub_lm {Dsxir.LM.Sycophant, [model: "sub"]}

  defp open(overrides \\ %{}) do
    Dsxir.Settings.context([lm: @root_lm], fn ->
      Bridge.open(
        Map.merge(
          %{snapshot: Dsxir.Settings.snapshot(), sub_lm: nil, max_llm_calls: 10, tools: []},
          overrides
        )
      )
    end)
  end

  defp echo_lm do
    stub(Dsxir.LM.Sycophant, :generate_text, fn _cfg, [%{content: prompt}], _opts ->
      {:ok, "r:" <> prompt, %Dsxir.Cost{calls: 1}}
    end)
  end

  test "prelude defines RLM helpers callable from the sandbox" do
    token = open()

    assert {:ok, _} =
             Sandbox.eval(
               Bridge.prelude(token) <> "\nRLM.submit(%{answer: \"x\"})",
               [],
               allowlist: Dsxir.Predictor.RLM.Allowlist
             )

    assert Bridge.take_submission(token) == {:ok, %{answer: "x"}}
    assert Bridge.take_submission(token) == :none
  end

  test "the latest submission wins" do
    token = open()
    :ok = Bridge.submit(token, %{answer: "first"})
    :ok = Bridge.submit(token, %{answer: "second"})

    assert Bridge.take_submission(token) == {:ok, %{answer: "second"}}
  end

  test "llm_query uses sub_lm and the opener's context" do
    test_pid = self()

    stub(Dsxir.LM.Sycophant, :generate_text, fn cfg, _msgs, _opts ->
      send(test_pid, {:called, cfg[:model], Dsxir.Settings.resolve(:metadata)})
      {:ok, "answer", %Dsxir.Cost{calls: 1}}
    end)

    token =
      Dsxir.context([metadata: %{tenant: "t1"}], fn -> open(%{sub_lm: @sub_lm}) end)

    assert Bridge.llm_query(token, "hi") == "answer"
    assert_received {:called, "sub", %{tenant: "t1"}}
  end

  test "the budget raises once over the limit" do
    echo_lm()
    token = open(%{max_llm_calls: 2})

    assert Bridge.llm_query(token, "a") == "r:a"
    assert Bridge.llm_query(token, "b") == "r:b"

    assert_raise RuntimeError, ~r/LLM call limit exceeded/, fn ->
      Bridge.llm_query(token, "c")
    end
  end

  test "budgets are separate per token" do
    echo_lm()
    one = open(%{max_llm_calls: 1})
    two = open(%{max_llm_calls: 1})

    assert Bridge.llm_query(one, "a") == "r:a"
    assert Bridge.llm_query(two, "b") == "r:b"
  end

  test "llm_query_batched returns results in order and marks failures" do
    stub(Dsxir.LM.Sycophant, :generate_text, fn _cfg, [%{content: prompt}], _opts ->
      case prompt do
        "bad" -> {:error, %RuntimeError{message: "provider down"}}
        p -> {:ok, "r:" <> p, %Dsxir.Cost{calls: 1}}
      end
    end)

    token = open()

    assert ["r:a", "[ERROR] " <> reason, "r:c"] =
             Bridge.llm_query_batched(token, ["a", "bad", "c"])

    assert reason =~ "provider down"
  end

  test "llm_query_batched with an empty list reserves nothing" do
    echo_lm()
    token = open(%{max_llm_calls: 1})

    assert Bridge.llm_query_batched(token, []) == []
    assert Bridge.llm_query(token, "a") == "r:a"
  end

  test "sub-LM calls are counted by Cost.track" do
    stub(Dsxir.LM.Sycophant, :generate_text, fn _cfg, _msgs, _opts ->
      {:ok, "x", %Dsxir.Cost{input_tokens: 5, calls: 1}}
    end)

    {_, cost} =
      Dsxir.Cost.track(fn ->
        token = open()
        Bridge.llm_query(token, "a")
      end)

    assert cost.input_tokens == 5
  end

  test "close removes every entry for the token" do
    echo_lm()
    token = open()
    Bridge.llm_query(token, "a")
    :ok = Bridge.submit(token, %{answer: "x"})

    :ok = Bridge.close(token)

    assert :ets.match(:dsxir_rlm_calls, {token, :_}) == []
    assert :ets.match(:dsxir_rlm_calls, {{token, :_}, :_}) == []
  end

  test "tool dispatches to ToolBridge" do
    double = %Tool{
      name: "double",
      description: "Doubles a number.",
      parameters: Zoi.object(%{n: Zoi.integer()}),
      function: fn %{n: n} -> n * 2 end
    }

    token = open(%{tools: [double]})

    assert Bridge.tool(token, "double", %{n: 2}) == "4"
    assert Bridge.tool(token, "nope", %{}) == "Unknown tool: nope"
  end

  test "batch workers die when the step times out" do
    test_pid = self()

    stub(Dsxir.LM.Sycophant, :generate_text, fn _cfg, _msgs, _opts ->
      send(test_pid, {:worker, self()})
      Process.sleep(5_000)
      {:ok, "late", %Dsxir.Cost{calls: 1}}
    end)

    token = open()

    assert {:error, %{type: :timeout}} =
             Sandbox.eval(Bridge.prelude(token) <> ~s|\nRLM.llm_query_batched(["a"])|, [],
               allowlist: Dsxir.Predictor.RLM.Allowlist,
               exec_timeout: 200
             )

    assert_receive {:worker, worker}
    ref = Process.monitor(worker)
    assert_receive {:DOWN, ^ref, :process, ^worker, _}, 1_000
  end

  test "a provider exit becomes an llm_query error in the sandbox" do
    stub(Dsxir.LM.Sycophant, :generate_text, fn _cfg, _msgs, _opts -> exit(:timeout) end)
    token = open()

    assert {:error, %{type: :exception, message: message}} =
             Sandbox.eval(Bridge.prelude(token) <> ~s|\nRLM.llm_query("a")|, [],
               allowlist: Dsxir.Predictor.RLM.Allowlist
             )

    assert message =~ "llm_query failed"
  end

  test "tools run with the opener's context" do
    tenant = %Tool{
      name: "tenant",
      description: "Returns the tenant.",
      parameters: Zoi.object(%{}),
      function: fn _ -> Dsxir.Settings.resolve(:metadata, %{})[:tenant] end
    }

    token = Dsxir.context([metadata: %{tenant: "t1"}], fn -> open(%{tools: [tenant]}) end)

    assert {:ok, %{value: "t1"}} =
             Sandbox.eval(Bridge.prelude(token) <> ~s|\nRLM.tool("tenant", %{})|, [],
               allowlist: Dsxir.Predictor.RLM.Allowlist
             )
  end

  test "a killed opener's call state is cleaned up" do
    double = %Tool{
      name: "double",
      description: "Doubles a number.",
      parameters: Zoi.object(%{n: Zoi.integer()}),
      function: fn %{n: n} -> n * 2 end
    }

    test_pid = self()

    opener =
      spawn(fn ->
        send(test_pid, {:token, open(%{tools: [double]})})
        Process.sleep(:infinity)
      end)

    assert_receive {:token, token}
    [{^token, %{tools_token: tools_token}}] = :ets.lookup(:dsxir_rlm_calls, token)

    Process.exit(opener, :kill)

    assert eventually(fn ->
             :ets.match(:dsxir_rlm_calls, {token, :_}) == [] and
               :ets.match(:dsxir_rlm_calls, {{token, :_}, :_}) == [] and
               :ets.lookup(:dsxir_codeact_tools, tools_token) == []
           end)
  end

  defp eventually(check, deadline_ms \\ 1_000) do
    cond do
      check.() ->
        true

      deadline_ms <= 0 ->
        false

      true ->
        Process.sleep(10)
        eventually(check, deadline_ms - 10)
    end
  end
end
