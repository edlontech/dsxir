defmodule Dsxir.Predictor.RLM.FormatTest do
  use ExUnit.Case, async: true

  alias Dsxir.Predictor.RLM.Format

  test "variables_info describes a long string without including it" do
    info = Format.variables_info(%{context: String.duplicate("a", 100_000)}, [:context])

    assert info =~ "context"
    assert info =~ "string"
    assert info =~ "100000"
    assert String.length(info) < 1_000
  end

  test "step_output shows printed output and the last value" do
    output = Format.step_output({:ok, %{stdio: "hi\n", inspected: "3", value: 3}}, 1_000)

    assert output =~ "hi"
    assert output =~ "=> 3"
  end

  test "step_output shows the error type and message" do
    result = {:error, %{type: :timeout, message: "Execution timeout - 50ms", stdio: ""}}

    assert Format.step_output(result, 1_000) =~ "[Error] timeout: Execution timeout - 50ms"
  end

  test "step_output keeps printed whitespace" do
    output = Format.step_output({:ok, %{stdio: "row  \n\n", inspected: "3", value: 3}}, 1_000)

    assert output == "row  \n\n=> 3"
  end

  test "history keeps an already truncated output intact" do
    output =
      Format.step_output(
        {:ok, %{stdio: String.duplicate("a", 100), inspected: "1", value: 1}},
        10
      )

    assert Format.history([%{reasoning: "r", code: "c", output: output}]) =~
             "(95 more chars truncated)"
  end

  test "truncate cuts at the limit" do
    cut = Format.truncate(String.duplicate("a", 30), 10)

    assert String.starts_with?(cut, String.duplicate("a", 10) <> "\n")
    assert String.ends_with?(cut, "(20 more chars truncated)")
    assert Format.truncate(String.duplicate("a", 10), 10) == String.duplicate("a", 10)
  end
end
