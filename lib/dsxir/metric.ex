defmodule Dsxir.Metric do
  @moduledoc """
  Metric contract used by `Dsxir.Evaluate` and the `Dsxir.Optimizer` family.

  A metric is any 3-arity function:

      (Dsxir.Example.t(), Dsxir.Prediction.t(), trace :: nil | list()) ->
        number() | boolean()

  The arity is fixed across v0+. The trace argument is `nil` outside
  `Dsxir.with_trace/1` (populated by `Dsxir.with_trace/1` when that helper
  lands); metrics that ignore it accept the positional argument and discard it.

  `apply/4` is the only sanctioned way to invoke a metric. It coerces booleans
  to floats and raises `Dsxir.Errors.Invalid.Metric` on any other return value
  so callers never branch on the metric's return shape.
  """

  alias Dsxir.Errors
  alias Dsxir.Example
  alias Dsxir.Prediction

  @gepa_feedback_slot :__dsxir_gepa_feedback__

  @type t ::
          (Dsxir.Example.t(), Dsxir.Prediction.t(), nil | list() ->
             number() | boolean())

  @doc """
  Invoke `metric` and coerce its return into a `float()`. Booleans become
  `1.0`/`0.0`; integers and floats pass through. Any other return raises
  `Dsxir.Errors.Invalid.Metric`.
  """
  @spec apply(t(), Dsxir.Example.t(), Dsxir.Prediction.t(), nil | list()) :: float()
  def apply(metric, %Dsxir.Example{} = example, %Dsxir.Prediction{} = prediction, trace)
      when is_function(metric, 3) do
    metric.(example, prediction, trace) |> coerce(example)
  end

  @doc """
  Reads and clears the GEPA feedback slot set by the most recent
  `Dsxir.Metric.apply/4` call in this process. Returns `nil` when no metric in
  this process returned `%Dsxir.Metric.ScoreWithFeedback{}`. Internal helper for
  `Dsxir.Optimizer.GEPA.Evaluator`; not part of the public metric contract.
  """
  @spec drain_gepa_feedback() :: Dsxir.Metric.ScoreWithFeedback.t() | nil
  def drain_gepa_feedback do
    case Process.delete(@gepa_feedback_slot) do
      %Dsxir.Metric.ScoreWithFeedback{} = swf -> swf
      _ -> nil
    end
  end

  @doc """
  Normalize text for answer comparison, as DSPy's `normalize_text`: Unicode
  NFD, lowercase, strip ASCII punctuation, drop the English articles "a",
  "an" and "the", and collapse whitespace.

      iex> Dsxir.Metric.normalize_text("The,  Eiffel  Tower!")
      "eiffel tower"
  """
  @spec normalize_text(String.t()) :: String.t()
  def normalize_text(text) when is_binary(text) do
    text
    |> String.normalize(:nfd)
    |> String.downcase()
    |> String.replace(~r/[[:punct:]]/, "")
    |> String.replace(~r/\b(a|an|the)\b/u, " ")
    |> String.split()
    |> Enum.join(" ")
  end

  @doc """
  Exact match, as DSPy's `EM`: true when `prediction` equals any of `answers`
  after `normalize_text/1`.

      iex> Dsxir.Metric.exact_match("The Eiffel Tower", ["Eiffel Tower", "Louvre"])
      true
  """
  @spec exact_match(String.t(), [String.t(), ...]) :: boolean()
  def exact_match(prediction, [_ | _] = answers) when is_binary(prediction) do
    normalized = normalize_text(prediction)
    Enum.any?(answers, &(normalize_text(&1) == normalized))
  end

  @doc """
  Highest token-level F1 of `prediction` against `answers`, as DSPy's `F1`.
  Both sides go through `normalize_text/1` and are split on whitespace.

      iex> Dsxir.Metric.f1("Eiffel Tower is in Paris", ["Paris"]) |> Float.round(2)
      0.33
  """
  @spec f1(String.t(), [String.t(), ...]) :: float()
  def f1(prediction, [_ | _] = answers) when is_binary(prediction) do
    tokens = tokens(prediction)

    answers
    |> Enum.map(&token_f1(tokens, tokens(&1)))
    |> Enum.max()
  end

  @doc """
  Highest HotPotQA-style F1 of `prediction` against `answers`, as DSPy's
  `HotPotF1`. Like `f1/2`, but when either normalized side is `"yes"`, `"no"`
  or `"noanswer"` and the two differ, the score is `0.0`.

      iex> Dsxir.Metric.hotpot_f1("yes", ["no"])
      0.0
  """
  @spec hotpot_f1(String.t(), [String.t(), ...]) :: float()
  def hotpot_f1(prediction, [_ | _] = answers) when is_binary(prediction) do
    normalized = normalize_text(prediction)

    answers
    |> Enum.map(&hotpot_score(normalized, normalize_text(&1)))
    |> Enum.max()
  end

  @doc """
  Token-level precision of `prediction` against a single `ground_truth`, as
  DSPy's `precision_score`: overlapping tokens over prediction tokens, after
  `normalize_text/1`.

      iex> Dsxir.Metric.precision("eiffel tower in paris", "eiffel tower")
      0.5
  """
  @spec precision(String.t(), String.t()) :: float()
  def precision(prediction, ground_truth)
      when is_binary(prediction) and is_binary(ground_truth) do
    pred_tokens = tokens(prediction)

    case overlap(pred_tokens, tokens(ground_truth)) do
      0 -> 0.0
      common -> common / length(pred_tokens)
    end
  end

  @doc """
  Metric comparing the prediction's `:answer` with the example's `:answer`
  label (a string or a list of accepted strings), as DSPy's
  `answer_exact_match`. With the default `frac: 1.0` it is `exact_match/2`;
  with a lower `:frac` it passes when `f1/2` reaches `frac`.

  Pass it as `&Dsxir.Metric.answer_exact_match/3`, or close over `:frac`:

      fn ex, pred, trace -> Dsxir.Metric.answer_exact_match(ex, pred, trace, frac: 0.8) end
  """
  @spec answer_exact_match(Example.t(), Prediction.t(), nil | list(), keyword()) :: boolean()
  def answer_exact_match(%Example{} = example, %Prediction{} = prediction, _trace, opts \\ []) do
    answers = example.data |> Map.fetch!(:answer) |> List.wrap()

    case Keyword.get(opts, :frac, 1.0) do
      frac when frac >= 1.0 -> exact_match(prediction.fields.answer, answers)
      frac -> f1(prediction.fields.answer, answers) >= frac
    end
  end

  @doc """
  Metric that passes when any passage in the prediction's `:context` contains
  any of the example's `:answer` labels as a contiguous run of tokens, as
  DSPy's `answer_passage_match`. Text is normalized with `normalize_text/1`
  and tokenized like DPR's `SimpleTokenizer`.
  """
  @spec answer_passage_match(Example.t(), Prediction.t(), nil | list()) :: boolean()
  def answer_passage_match(%Example{} = example, %Prediction{} = prediction, _trace) do
    answers = example.data |> Map.fetch!(:answer) |> List.wrap() |> Enum.map(&dpr_tokens/1)

    prediction.fields.context
    |> List.wrap()
    |> Enum.any?(fn passage ->
      tokens = dpr_tokens(passage)
      Enum.any?(answers, &contains_run?(tokens, &1))
    end)
  end

  defp tokens(text), do: text |> normalize_text() |> String.split()

  @hotpot_labels ["yes", "no", "noanswer"]

  defp hotpot_score(pred, gold)
       when pred != gold and (pred in @hotpot_labels or gold in @hotpot_labels),
       do: 0.0

  defp hotpot_score(pred, gold), do: token_f1(String.split(pred), String.split(gold))

  defp token_f1(pred_tokens, gold_tokens) do
    case overlap(pred_tokens, gold_tokens) do
      0 ->
        0.0

      common ->
        precision = common / length(pred_tokens)
        recall = common / length(gold_tokens)
        2 * precision * recall / (precision + recall)
    end
  end

  defp overlap(pred_tokens, gold_tokens) do
    gold_counts = Enum.frequencies(gold_tokens)

    pred_tokens
    |> Enum.frequencies()
    |> Enum.reduce(0, fn {token, n}, acc -> acc + min(n, Map.get(gold_counts, token, 0)) end)
  end

  # DPR SimpleTokenizer: a run of letters, digits and marks, or any other single visible character.
  defp dpr_tokens(text) do
    ~r/[\p{L}\p{N}\p{M}]+|[^\p{Z}\p{C}]/u
    |> Regex.scan(normalize_text(text))
    |> List.flatten()
  end

  defp contains_run?([_ | rest] = tokens, run),
    do: List.starts_with?(tokens, run) or contains_run?(rest, run)

  defp contains_run?([], run), do: run == []

  defp coerce(true, _example), do: 1.0
  defp coerce(false, _example), do: 0.0
  defp coerce(n, _example) when is_integer(n), do: n * 1.0
  defp coerce(n, _example) when is_float(n), do: n

  defp coerce(%Dsxir.Metric.ScoreWithFeedback{} = swf, example) do
    Process.put(@gepa_feedback_slot, swf)
    swf.score |> aggregate(example) |> coerce(example)
  end

  defp coerce(other, example) do
    raise %Errors.Invalid.Metric{
      example: example,
      returned: other,
      expected: "number() | boolean()"
    }
  end

  defp aggregate(score, _example) when is_number(score), do: score

  defp aggregate(%{} = score_map, _example) when map_size(score_map) > 0 do
    apply_aggregator(score_map, resolve_aggregator())
  end

  defp aggregate(other, example) do
    raise %Errors.Invalid.Metric{
      example: example,
      returned: other,
      expected: "float() | %{atom() => float()} inside ScoreWithFeedback.score"
    }
  end

  defp resolve_aggregator do
    case Application.get_env(:dsxir, :objective_aggregator, :mean) do
      :mean ->
        :mean

      :min ->
        :min

      :max ->
        :max

      {m, f} when is_atom(m) and is_atom(f) ->
        {m, f}

      other ->
        raise %Errors.Invalid.Configuration{
          key: :objective_aggregator,
          value: other,
          reason: "expected :mean | :min | :max | {module, fun}"
        }
    end
  end

  defp apply_aggregator(score_map, :mean) do
    values = Map.values(score_map)
    Enum.sum(values) / length(values)
  end

  defp apply_aggregator(score_map, :min), do: score_map |> Map.values() |> Enum.min()
  defp apply_aggregator(score_map, :max), do: score_map |> Map.values() |> Enum.max()
  defp apply_aggregator(score_map, {m, f}), do: apply(m, f, [score_map])
end
