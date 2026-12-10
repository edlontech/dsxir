defmodule Dsxir.Optimizer.InferRulesTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Optimizer.InferRules
  alias Dsxir.OptimizerSession
  alias Dsxir.Program
  alias Dsxir.Test.Fixtures.QA

  setup :set_mimic_global

  setup do
    Mimic.copy(Dsxir.LM.Sycophant)
    :ok
  end

  # Rules calls (the prompt names `natural_language_rules`) go to `rules_fun`,
  # which gets the LM config (carrying the nonce) and the inspected messages.
  # Task calls answer well only when the instruction carries "rule-1".
  defp stub_lm(rules_fun) do
    Mimic.stub(Dsxir.LM.Sycophant, :generate_text, fn config, messages, _opts ->
      text = inspect(messages)

      if text =~ "natural_language_rules", do: rules_fun.(config, text), else: task_reply(text)
    end)
  end

  defp task_reply(text) do
    answer = if text =~ "rule-1", do: "good-x", else: "bad-x"
    {:ok, "[[ ## a ## ]]\n#{answer}", Dsxir.LM.empty_usage()}
  end

  defp rules_reply(rules) do
    {:ok, "[[ ## reasoning ## ]]\nr\n\n[[ ## natural_language_rules ## ]]\n#{rules}\n",
     Dsxir.LM.empty_usage()}
  end

  # Candidate 0 gets "rule-0"; every later candidate gets "rule-1", so 1 and 2 tie.
  defp rules_by_candidate(config, _text) do
    {:infer_rules, idx, :answer} = Keyword.fetch!(config, :_dsxir_nonce)
    rules_reply("rule-#{min(idx, 1)}")
  end

  defp good_metric(_e, %Dsxir.Prediction{fields: %{a: a}}, _t) when is_binary(a) do
    if String.starts_with?(a, "good-"), do: 1.0, else: 0.0
  end

  defp run(fun), do: Dsxir.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fun)

  defp trainset, do: Enum.take(QA.trainset_10(), 4)

  defp student do
    prog = Program.new(QA.Prog)
    state = Program.get_state(prog, :answer)
    Program.put_state(prog, :answer, %{state | instructions_override: "Answer briefly."})
  end

  test "appends induced rules to the instruction and keeps the earliest best candidate" do
    stub_lm(&rules_by_candidate/2)

    run(fn ->
      {:ok, best, stats} =
        InferRules.compile(student(), trainset(), &good_metric/3, num_candidates: 3)

      assert stats.best_candidate == 1
      assert stats.best_score == 100.0

      assert Enum.map(stats.candidates, &{&1.candidate, &1.score}) == [
               {1, 100.0},
               {2, 100.0},
               {0, 0.0}
             ]

      assert Program.get_state(best, :answer).instructions_override ==
               "Answer briefly.\n\n" <>
                 "Please adhere to the following rules when making your prediction:\nrule-1"

      assert Program.get_state(best, :answer).demos != []
    end)
  end

  test "without :valset, rules come from the first half of the trainset reduced to signature fields" do
    parent = self()

    stub_lm(fn config, text ->
      send(parent, {:rules_prompt, text})
      rules_by_candidate(config, text)
    end)

    trainset = [
      Dsxir.Example.new(%{q: "first-q", a: "first-a", note: "secret"}, input_keys: [:q])
      | tl(trainset())
    ]

    run(fn ->
      {:ok, _best, _stats} =
        InferRules.compile(student(), trainset, &good_metric/3, num_candidates: 1)
    end)

    assert_received {:rules_prompt, prompt}
    assert prompt =~ "q: first-q"
    assert prompt =~ "a: first-a"
    assert prompt =~ "Capital of France?"
    refute prompt =~ "secret"
    refute prompt =~ "Author of"
    refute prompt =~ "Largest planet?"
  end

  defp context_window_error, do: {:error, %Dsxir.Errors.LM.ContextWindow{model_id: "stub"}}

  defp example_count(text), do: length(String.split(text, "Input Fields:")) - 1

  test "drops examples until the rules prompt fits the context window" do
    parent = self()
    Mimic.stub(Dsxir.LM.Sycophant, :generate_object, fn _, _, _, _ -> context_window_error() end)

    stub_lm(fn config, text ->
      send(parent, {:examples, example_count(text)})

      if example_count(text) > 1,
        do: context_window_error(),
        else: rules_by_candidate(config, text)
    end)

    run(fn ->
      {:ok, _best, stats} =
        InferRules.compile(student(), trainset(), &good_metric/3, num_candidates: 1)

      assert hd(stats.candidates).rules == %{answer: "rule-0"}
    end)

    assert_received {:examples, 2}
    assert_received {:examples, 1}
  end

  test "a rules call that never fits fails compile/4 and is an error trial in session mode" do
    Mimic.stub(Dsxir.LM.Sycophant, :generate_object, fn _, _, _, _ -> context_window_error() end)
    stub_lm(fn _config, _text -> context_window_error() end)

    run(fn ->
      assert {:error,
              %Dsxir.Errors.Adapter.FallbackExhausted{
                last_error: %Dsxir.Errors.LM.ContextWindow{}
              }} = InferRules.compile(student(), trainset(), &good_metric/3, num_candidates: 2)

      {:ok, _best, stats} =
        OptimizerSession.compile(InferRules, student(), trainset(), &good_metric/3,
          num_candidates: 2
        )

      assert stats.trials_completed == 0
      assert stats.errors == 2
    end)
  end

  test "session mode runs one candidate per trial and keeps the best; state round-trips" do
    stub_lm(&rules_by_candidate/2)
    assert {:ok, InferRules} = Dsxir.Optimizer.checkpointable?(InferRules)

    run(fn ->
      {:ok, sampler, 3} =
        InferRules.init_session(student(), trainset(), &good_metric/3, num_candidates: 3)

      {:ok, blob, version} = InferRules.serialize_state(sampler)
      assert {:ok, ^sampler} = InferRules.deserialize_state(blob, version)

      {:ok, best, stats} =
        OptimizerSession.compile(InferRules, student(), trainset(), &good_metric/3,
          num_candidates: 3
        )

      assert stats.trials_completed == 3
      assert stats.best_score == 100.0
      assert Program.get_state(best, :answer).instructions_override =~ "rule-1"
    end)
  end
end
