defmodule Dsxir.Integration.MetricJudgeLiveTest do
  @moduledoc """
  Live-LM acceptance for `Dsxir.Metric.Judge`. Tagged `:integration` and
  excluded from the default `mix test` run. Opt in with `mix test.integration`
  or `mix test --include integration test/dsxir/integration/metric_judge_live_test.exs`.

  Requires `OPENAI_API_KEY`; skipped when missing. Asserts only clear-cut
  orderings (a correct response beats an unrelated one) and score ranges, not
  exact scores.
  """

  use ExUnit.Case, async: false

  alias Dsxir.Example
  alias Dsxir.Metric.Judge
  alias Dsxir.Prediction

  @moduletag :integration
  @moduletag timeout: 300_000

  @model "openai:gpt-5.4-mini"

  setup_all do
    case System.get_env("OPENAI_API_KEY") do
      key when is_binary(key) and key != "" ->
        Dsxir.configure(adapter: Dsxir.Adapter.Chat)
        {:ok, lm: {Dsxir.LM.Sycophant, [model: @model, api_key: key]}}

      _ ->
        {:skip, "OPENAI_API_KEY not set"}
    end
  end

  defp example do
    Example.new(
      %{
        question: "What is the capital of France and which river runs through it?",
        response: "The capital of France is Paris, and the Seine runs through it."
      },
      input_keys: [:question]
    )
  end

  @good "Paris is the capital of France. The river Seine flows through the city."
  @bad "Bananas are a good source of potassium."

  defp judge(lm, metric, fields, trace \\ nil) do
    Dsxir.context([lm: lm], fn ->
      Dsxir.Metric.apply(metric, example(), %Prediction{fields: fields}, trace)
    end)
  end

  test "semantic_f1 scores a correct response above an unrelated one", %{lm: lm} do
    metric = Judge.semantic_f1()
    good = judge(lm, metric, %{response: @good})
    bad = judge(lm, metric, %{response: @bad})

    assert good >= 0.66
    assert bad <= 0.3
    assert good > bad
  end

  test "decompositional semantic_f1 returns pass/fail under a trace", %{lm: lm} do
    metric = Judge.semantic_f1(decompositional: true)

    assert judge(lm, metric, %{response: @good}, []) == 1.0
    assert judge(lm, metric, %{response: @bad}, []) == 0.0
  end

  test "complete_and_grounded penalizes a response its context does not support", %{lm: lm} do
    metric = Judge.complete_and_grounded()

    grounded =
      judge(lm, metric, %{
        response: @good,
        context: [
          "Paris is the capital and largest city of France.",
          "The Seine flows through the heart of Paris."
        ]
      })

    ungrounded =
      judge(lm, metric, %{
        response: @good,
        context: ["The Danube flows through Vienna and Budapest."]
      })

    assert grounded >= 0.66
    assert grounded > ungrounded
  end
end
