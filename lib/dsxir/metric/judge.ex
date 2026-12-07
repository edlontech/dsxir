defmodule Dsxir.Metric.Judge do
  @moduledoc """
  LLM-judge metrics, ported from DSPy's `SemanticF1` and `CompleteAndGrounded`
  (`dspy/evaluate/auto_evaluation.py`).

  Each function returns a `t:Dsxir.Metric.t/0`. The judge runs a
  `Dsxir.Predictor.ChainOfThought` call on the configured LM; to judge with a
  different LM, wrap the evaluation in `Dsxir.context/2`.

  Examples must carry `:question` and `:response` and predictions `:response`;
  `complete_and_grounded/1` also reads the prediction's `:context` (a string or
  a list of passages).

  Like DSPy, the metric returns the score in `[0.0, 1.0]` when `trace` is `nil`
  (evaluation) and `score >= threshold` when a trace is present
  (bootstrapping).

      metric = Dsxir.Metric.Judge.semantic_f1(threshold: 0.7)
      %Dsxir.Evaluate{devset: devset, metric: metric} |> Dsxir.Evaluate.run(program)
  """

  alias Dsxir.Example
  alias Dsxir.Prediction
  alias Dsxir.Predictor.ChainOfThought

  @default_threshold 0.66

  defmodule SemanticRecallPrecision do
    @moduledoc false
    use Dsxir.Signature

    signature do
      instruction """
      Compare a system's response to the ground truth to compute its recall and precision.
      If asked to reason, enumerate key ideas in each response, and whether they are present in the other response.
      """

      input :question, :string
      input :ground_truth, :string
      input :system_response, :string

      output :recall, Zoi.number(),
        desc: "fraction (out of 1.0) of ground truth covered by the system response"

      output :precision, Zoi.number(),
        desc: "fraction (out of 1.0) of system response covered by the ground truth"
    end
  end

  defmodule DecompositionalSemanticRecallPrecision do
    @moduledoc false
    use Dsxir.Signature

    signature do
      instruction """
      Compare a system's response to the ground truth to compute recall and precision of key ideas.
      You will first enumerate key ideas in each response, discuss their overlap, and then report recall and precision.
      """

      input :question, :string
      input :ground_truth, :string
      input :system_response, :string

      output :ground_truth_key_ideas, :string,
        desc: "enumeration of key ideas in the ground truth"

      output :system_response_key_ideas, :string,
        desc: "enumeration of key ideas in the system response"

      output :discussion, :string,
        desc: "discussion of the overlap between ground truth and system response"

      output :recall, Zoi.number(),
        desc: "fraction (out of 1.0) of ground truth covered by the system response"

      output :precision, Zoi.number(),
        desc: "fraction (out of 1.0) of system response covered by the ground truth"
    end
  end

  defmodule AnswerCompleteness do
    @moduledoc false
    use Dsxir.Signature

    signature do
      instruction """
      Estimate the completeness of a system's responses, against the ground truth.
      You will first enumerate key ideas in each response, discuss their overlap, and then report completeness.
      """

      input :question, :string
      input :ground_truth, :string
      input :system_response, :string

      output :ground_truth_key_ideas, :string,
        desc: "enumeration of key ideas in the ground truth"

      output :system_response_key_ideas, :string,
        desc: "enumeration of key ideas in the system response"

      output :discussion, :string,
        desc: "discussion of the overlap between ground truth and system response"

      output :completeness, Zoi.number(),
        desc: "fraction (out of 1.0) of ground truth covered by the system response"
    end
  end

  defmodule AnswerGroundedness do
    @moduledoc false
    use Dsxir.Signature

    signature do
      instruction """
      Estimate the groundedness of a system's responses, against real retrieved documents written by people.
      You will first enumerate whatever non-trivial or check-worthy claims are made in the system response, and then
      discuss the extent to which some or all of them can be deduced from the retrieved context and basic commonsense.
      """

      input :question, :string
      input :retrieved_context, :string
      input :system_response, :string

      output :system_response_claims, :string,
        desc: "enumeration of non-trivial or check-worthy claims in the system response"

      output :discussion, :string,
        desc: "discussion of how supported the claims are by the retrieved context"

      output :groundedness, Zoi.number(),
        desc: "fraction (out of 1.0) of system response supported by the retrieved context"
    end
  end

  @doc """
  Semantic F1: the judge estimates recall and precision of the prediction's
  `:response` against the example's `:response`, and the metric is their F1.

  Options:

    * `:threshold` - minimum score that passes when a trace is present.
      Defaults to `#{@default_threshold}`.
    * `:decompositional` - when `true`, the judge first enumerates and
      discusses key ideas before scoring. Defaults to `false`.
  """
  @spec semantic_f1(keyword()) :: Dsxir.Metric.t()
  def semantic_f1(opts \\ []) do
    threshold = Keyword.get(opts, :threshold, @default_threshold)

    signature =
      if Keyword.get(opts, :decompositional, false),
        do: DecompositionalSemanticRecallPrecision,
        else: SemanticRecallPrecision

    fn %Example{data: data}, %Prediction{fields: fields}, trace ->
      scores =
        judge(signature, %{
          question: data.question,
          ground_truth: data.response,
          system_response: fields.response
        })

      scores.precision |> f1(scores.recall) |> finalize(trace, threshold)
    end
  end

  @doc """
  Completeness and groundedness: one judge call scores how much of the
  example's `:response` the prediction's `:response` covers, a second scores
  how much of the prediction's `:response` the prediction's `:context`
  supports. The metric is the F1 of the two.

  Options:

    * `:threshold` - minimum score that passes when a trace is present.
      Defaults to `#{@default_threshold}`.
  """
  @spec complete_and_grounded(keyword()) :: Dsxir.Metric.t()
  def complete_and_grounded(opts \\ []) do
    threshold = Keyword.get(opts, :threshold, @default_threshold)

    fn %Example{data: data}, %Prediction{fields: fields}, trace ->
      completeness =
        judge(AnswerCompleteness, %{
          question: data.question,
          ground_truth: data.response,
          system_response: fields.response
        })

      groundedness =
        judge(AnswerGroundedness, %{
          question: data.question,
          retrieved_context: fields.context |> List.wrap() |> Enum.join("\n\n"),
          system_response: fields.response
        })

      groundedness.groundedness |> f1(completeness.completeness) |> finalize(trace, threshold)
    end
  end

  defp judge(signature, inputs) do
    {_state, %Prediction{fields: fields}} =
      ChainOfThought.forward(%Dsxir.Program.State{}, signature, inputs, [])

    fields
  end

  defp f1(precision, recall) do
    precision = clamp(precision)
    recall = clamp(recall)
    if precision + recall == 0, do: 0.0, else: 2 * precision * recall / (precision + recall)
  end

  defp clamp(x), do: x |> max(0.0) |> min(1.0)

  defp finalize(score, nil, _threshold), do: score
  defp finalize(score, _trace, threshold), do: score >= threshold
end
