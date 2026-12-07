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
