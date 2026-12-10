defmodule Dsxir.Predictor.RLM.SignaturesTest do
  use ExUnit.Case, async: true

  alias Dsxir.Predictor.RLM.Signatures
  alias Dsxir.Primitives.Tool
  alias Dsxir.Signature.Runtime

  defmodule BookQA do
    use Dsxir.Signature

    signature do
      instruction("Answer the question about the book.")
      input(:context, :string)
      input(:query, :string)
      output(:answer, :string)
    end
  end

  defmodule Counts do
    use Dsxir.Signature

    signature do
      instruction("")
      input(:text, :string)
      output(:total, :integer)
      output(:other, Zoi.integer())
    end
  end

  defmodule Unusual do
    use Dsxir.Signature

    signature do
      input(:text, :string)
      output(:kind, Zoi.atom())
      output(:tag, Zoi.literal("{max_llm_calls}"))
    end
  end

  defp double_tool do
    %Tool{
      name: "double",
      description: "Doubles a number.",
      parameters: Zoi.object(%{n: Zoi.integer()}),
      function: fn %{n: n} -> n * 2 end
    }
  end

  test "action signature hides the user's inputs" do
    sig = Signatures.action(BookQA, max_llm_calls: 37)

    assert Enum.map(sig.fields, & &1.name) ==
             [:variables_info, :repl_history, :iteration, :reasoning, :code]

    assert sig.instruction =~ "`context`"
    assert sig.instruction =~ "RLM.llm_query"
    assert sig.instruction =~ "RLM.submit"
    assert sig.instruction =~ ~s|- answer: {"type":"string"}|
    assert sig.instruction =~ "37"
    assert String.starts_with?(sig.instruction, "Answer the question about the book.\n\n")
  end

  test "action instruction lists tools only when given" do
    with_tools = Signatures.action(BookQA, max_llm_calls: 5, tools: [double_tool()])
    without = Signatures.action(BookQA, max_llm_calls: 5)

    assert with_tools.instruction =~ "RLM.tool(name, args)"
    assert with_tools.instruction =~ "- double:"
    refute without.instruction =~ "RLM.tool(name, args)"
    refute without.instruction =~ "- double:"
  end

  test "action instruction gives each output's type whatever way it was declared" do
    sig = Signatures.action(Counts, max_llm_calls: 5)

    assert sig.instruction =~ ~s|- total: {"type":"integer"}|
    assert sig.instruction =~ ~s|- other: {"type":"integer"}|
  end

  test "outputs whose schema has no JSON form still render" do
    sig = Signatures.action(Unusual, max_llm_calls: 5)

    assert sig.instruction =~ "- kind: "
    assert sig.instruction =~ "{max_llm_calls}"
  end

  test "an empty instruction adds no prefix or objective" do
    assert String.starts_with?(
             Signatures.action(Counts, max_llm_calls: 5).instruction,
             "You are tasked"
           )

    refute Signatures.extract(Counts).instruction =~ "objective"
  end

  test "extract signature outputs the user's outputs" do
    sig = Signatures.extract(BookQA)

    assert Runtime.outputs(sig) == Runtime.outputs(BookQA)
    assert Enum.map(Runtime.inputs(sig), & &1.name) == [:variables_info, :repl_history]
    assert sig.instruction =~ "Answer the question about the book."
  end
end
