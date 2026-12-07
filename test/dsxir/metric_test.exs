defmodule Dsxir.MetricTest do
  use ExUnit.Case, async: true

  alias Dsxir.Errors.Invalid.Metric, as: MetricErr

  defp ex, do: Dsxir.Example.new(%{q: "x", a: "y"}, input_keys: [:q])
  defp pred, do: %Dsxir.Prediction{fields: %{a: "y"}}

  test "true coerces to 1.0" do
    metric = fn _e, _p, _t -> true end
    assert Dsxir.Metric.apply(metric, ex(), pred(), nil) == 1.0
  end

  test "false coerces to 0.0" do
    metric = fn _e, _p, _t -> false end
    assert Dsxir.Metric.apply(metric, ex(), pred(), nil) == 0.0
  end

  test "integer coerces to float" do
    metric = fn _e, _p, _t -> 1 end
    assert Dsxir.Metric.apply(metric, ex(), pred(), nil) === 1.0
  end

  test "float passes through" do
    metric = fn _e, _p, _t -> 0.42 end
    assert Dsxir.Metric.apply(metric, ex(), pred(), nil) === 0.42
  end

  test "garbage return raises Invalid.Metric with the offending value" do
    metric = fn _e, _p, _t -> :ok end

    assert_raise MetricErr, fn ->
      Dsxir.Metric.apply(metric, ex(), pred(), nil)
    end
  end

  test "trace is forwarded as positional argument and may be a list" do
    metric = fn _e, _p, trace -> if is_list(trace), do: 1.0, else: 0.0 end
    assert Dsxir.Metric.apply(metric, ex(), pred(), [{:p, %{}, %{}, []}]) == 1.0
    assert Dsxir.Metric.apply(metric, ex(), pred(), nil) == 0.0
  end

  describe "normalize_text/1" do
    test "lowercases, strips punctuation and articles, collapses whitespace" do
      assert Dsxir.Metric.normalize_text("The,  Eiffel  Tower!") == "eiffel tower"
      assert Dsxir.Metric.normalize_text("An apple a day") == "apple day"
    end

    test "keeps articles inside words" do
      assert Dsxir.Metric.normalize_text("Theatre and anthem") == "theatre and anthem"
    end

    test "applies NFD so precomposed and decomposed forms match" do
      assert Dsxir.Metric.normalize_text("Caf\u00e9") == Dsxir.Metric.normalize_text("Cafe\u0301")
    end
  end

  describe "exact_match/2" do
    test "matches any answer after normalization" do
      assert Dsxir.Metric.exact_match("The Eiffel Tower", ["Louvre", "eiffel tower!"])
      assert Dsxir.Metric.exact_match("paris", ["Paris"])
      refute Dsxir.Metric.exact_match("paris", ["Paris, France"])
    end
  end

  describe "f1/2" do
    test "takes the best token F1 across answers" do
      assert_in_delta Dsxir.Metric.f1("Eiffel Tower is in Paris", ["Paris"]), 1 / 3, 1.0e-9
      assert Dsxir.Metric.f1("the Eiffel Tower", ["Louvre", "Eiffel Tower"]) == 1.0
    end

    test "counts repeated tokens only as often as they overlap" do
      # overlap 1 ("paris" once in gold): precision 1/2, recall 1/1
      assert_in_delta Dsxir.Metric.f1("paris paris", ["paris"]), 2 / 3, 1.0e-9
    end

    test "no overlap scores 0.0" do
      assert Dsxir.Metric.f1("london", ["paris"]) == 0.0
      assert Dsxir.Metric.f1("", [""]) == 0.0
    end
  end

  describe "hotpot_f1/2" do
    test "zeroes mismatched yes/no/noanswer labels" do
      assert Dsxir.Metric.hotpot_f1("yes", ["no"]) == 0.0
      assert Dsxir.Metric.hotpot_f1("yes it is", ["yes"]) == 0.0
      assert Dsxir.Metric.hotpot_f1("Yes.", ["no", "yes"]) == 1.0
    end

    test "falls back to token F1 otherwise" do
      assert_in_delta Dsxir.Metric.hotpot_f1("Eiffel Tower is in Paris", ["Paris"]), 1 / 3, 1.0e-9
    end
  end

  describe "precision/2" do
    test "is overlap over prediction tokens" do
      assert Dsxir.Metric.precision("eiffel tower in paris", "eiffel tower") == 0.5
      assert Dsxir.Metric.precision("London", "Paris") == 0.0
    end
  end

  describe "answer_exact_match/4" do
    defp qa(answer),
      do: Dsxir.Example.new(%{question: "q", answer: answer}, input_keys: [:question])

    defp answered(answer), do: %Dsxir.Prediction{fields: %{answer: answer}}

    test "accepts a string or a list of answers" do
      assert Dsxir.Metric.answer_exact_match(qa("Paris"), answered("paris."), nil)
      assert Dsxir.Metric.answer_exact_match(qa(["Lyon", "Paris"]), answered("Paris"), nil)
      refute Dsxir.Metric.answer_exact_match(qa("Paris"), answered("Lyon"), nil)
    end

    test "frac below 1.0 passes on F1 threshold" do
      ex = qa(["Eiffel Tower", "Louvre"])
      pred = answered("The Eiffel Tower in Paris")

      refute Dsxir.Metric.answer_exact_match(ex, pred, nil)
      assert Dsxir.Metric.answer_exact_match(ex, pred, nil, frac: 0.5)
      refute Dsxir.Metric.answer_exact_match(ex, pred, nil, frac: 0.9)
    end

    test "works through Metric.apply/4" do
      metric = &Dsxir.Metric.answer_exact_match/3
      assert Dsxir.Metric.apply(metric, qa("Paris"), answered("Paris"), nil) == 1.0
    end
  end

  describe "answer_passage_match/3" do
    defp retrieved(passages), do: %Dsxir.Prediction{fields: %{context: passages}}

    test "passes when a passage contains the answer as whole tokens" do
      passages = ["Nothing here.", "The Eiffel Tower is in Paris."]

      assert Dsxir.Metric.answer_passage_match(qa("eiffel tower"), retrieved(passages), nil)
      assert Dsxir.Metric.answer_passage_match(qa(["Louvre", "Paris"]), retrieved(passages), nil)
      refute Dsxir.Metric.answer_passage_match(qa("Louvre"), retrieved(passages), nil)
    end

    test "does not match inside a longer word" do
      refute Dsxir.Metric.answer_passage_match(qa("Paris"), retrieved(["Parisian cafes"]), nil)
    end
  end
end
