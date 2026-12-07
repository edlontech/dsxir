defmodule Dsxir.Metric.JudgeTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Metric.Judge

  setup :set_mimic_from_context

  @lm {Dsxir.LM.Sycophant, [model: "stub"]}

  defp example,
    do:
      Dsxir.Example.new(%{question: "Capital of France?", response: "Paris."},
        input_keys: [:question]
      )

  defp reply(fields) do
    fn _config, _msgs, _opts ->
      text = Enum.map_join(fields, "\n", fn {k, v} -> "[[ ## #{k} ## ]]\n#{v}" end)
      {:ok, text, Dsxir.LM.empty_usage()}
    end
  end

  defp run(metric, pred, trace) do
    Dsxir.context([lm: @lm], fn -> metric.(example(), pred, trace) end)
  end

  describe "semantic_f1/1" do
    test "returns the F1 of judged precision and recall without a trace" do
      expect(
        Dsxir.LM.Sycophant,
        :generate_text,
        reply(reasoning: "ok", recall: 1, precision: 0.5)
      )

      pred = %Dsxir.Prediction{fields: %{response: "Paris, in Europe."}}
      assert_in_delta run(Judge.semantic_f1(), pred, nil), 2 / 3, 1.0e-9
    end

    test "returns a threshold boolean with a trace" do
      expect(
        Dsxir.LM.Sycophant,
        :generate_text,
        2,
        reply(reasoning: "ok", recall: 0.5, precision: 0.5)
      )

      pred = %Dsxir.Prediction{fields: %{response: "Paris"}}
      refute run(Judge.semantic_f1(), pred, [])
      assert run(Judge.semantic_f1(threshold: 0.5), pred, [])
    end

    test "decompositional judge clamps out-of-range scores" do
      expect(
        Dsxir.LM.Sycophant,
        :generate_text,
        reply(
          reasoning: "ok",
          ground_truth_key_ideas: "Paris",
          system_response_key_ideas: "Paris",
          discussion: "same",
          recall: 1.4,
          precision: 1
        )
      )

      pred = %Dsxir.Prediction{fields: %{response: "Paris"}}
      assert run(Judge.semantic_f1(decompositional: true), pred, nil) == 1.0
    end
  end

  describe "complete_and_grounded/1" do
    test "combines completeness and groundedness, passing joined context to the judge" do
      expect(
        Dsxir.LM.Sycophant,
        :generate_text,
        reply(
          reasoning: "ok",
          ground_truth_key_ideas: "Paris",
          system_response_key_ideas: "Paris",
          discussion: "same",
          completeness: 1.0
        )
      )

      expect(Dsxir.LM.Sycophant, :generate_text, fn config, msgs, opts ->
        prompt = Enum.map_join(msgs, "\n", &inspect(&1.content))
        assert prompt =~ "Paris is the capital."
        assert prompt =~ "France is in Europe."

        reply(
          reasoning: "ok",
          system_response_claims: "Paris",
          discussion: "ok",
          groundedness: 0.5
        ).(
          config,
          msgs,
          opts
        )
      end)

      pred = %Dsxir.Prediction{
        fields: %{response: "Paris", context: ["Paris is the capital.", "France is in Europe."]}
      }

      assert_in_delta run(Judge.complete_and_grounded(), pred, nil), 2 / 3, 1.0e-9
    end
  end
end
