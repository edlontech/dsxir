defmodule Dsxir.Predictor.RLMTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Predictor.RLM
  alias Dsxir.Program.State, as: PState

  defmodule BookQA do
    use Dsxir.Signature

    signature do
      instruction("Answer the question about the book.")
      input(:context, :string)
      input(:query, :string)
      output(:answer, :string)
    end
  end

  setup :set_mimic_from_context

  @sub_lm {Dsxir.LM.Sycophant, [model: "sub"]}

  defp canned(fields) do
    text = Enum.map_join(fields, "\n", fn {name, value} -> "[[ ## #{name} ## ]]\n#{value}" end)
    {:ok, text, %Dsxir.Cost{calls: 1}}
  end

  defp text_of(msgs) do
    Enum.map_join(msgs, "\n", fn %{content: content} -> to_string(content) end)
  end

  # Scripts the LMs. `steps` is the code the root LM writes at each step;
  # `sub` answers sub-LM prompts. The extract step answers "extracted".
  defp stub_lms(steps, sub \\ fn prompt -> {:ok, "sub:" <> prompt, %Dsxir.Cost{calls: 1}} end) do
    test_pid = self()

    stub(Dsxir.LM.Sycophant, :generate_text, fn cfg, msgs, _opts ->
      text = text_of(msgs)

      cond do
        cfg[:model] == "sub" ->
          sub.(text)

        text =~ "extract the final outputs now" ->
          canned(answer: "extracted")

        true ->
          send(test_pid, {:root_messages, msgs})
          [_, i] = Regex.run(~r/\[\[ ## iteration ## \]\]\s*(\d+)\//, text)
          canned(reasoning: "step #{i}", code: Enum.at(steps, String.to_integer(i) - 1, ""))
      end
    end)
  end

  defp run(inputs, opts \\ []) do
    Dsxir.Settings.context([lm: {Dsxir.LM.Sycophant, [model: "root"]}], fn ->
      {%PState{}, pred} =
        RLM.forward(%PState{}, BookQA, inputs, Keyword.put_new(opts, :sub_lm, @sub_lm))

      pred
    end)
  end

  @inputs %{context: "Once upon a time the captain was betrayed by the cook.", query: "Who?"}

  test "a three-step run returns outputs and trajectory" do
    stub_lms([
      "IO.puts(String.length(context))",
      "```elixir\nsummary = RLM.llm_query(\"summarize: \" <> String.slice(context, 0, 10))\n```",
      "RLM.submit(%{answer: summary})"
    ])

    pred = run(@inputs)

    assert pred.fields.answer == "sub:summarize: Once upon "
    assert [first, _, last] = pred.fields.trajectory
    assert first.output =~ Integer.to_string(String.length(@inputs.context))
    assert last.output =~ "SUBMITTED"
  end

  test "a 1MB context never reaches the root LM" do
    stub_lms(["IO.puts(String.length(context))", "RLM.submit(%{answer: \"done\"})"])

    pred = run(%{context: String.duplicate("a", 1_000_000), query: "len?"})

    assert pred.fields.answer == "done"

    for _ <- 1..2 do
      assert_received {:root_messages, msgs}
      assert Enum.all?(msgs, fn %{content: c} -> String.length(to_string(c)) < 50_000 end)
    end
  end

  test "exceeding max_llm_calls shows an error and does not crash" do
    stub_lms([
      "RLM.llm_query(\"a\")\nRLM.llm_query(\"b\")",
      "RLM.submit(%{answer: \"ok\"})"
    ])

    pred = run(@inputs, max_llm_calls: 1)

    assert hd(pred.fields.trajectory).output =~ "LLM call limit exceeded"
    assert pred.fields.answer == "ok"
  end

  test "an invalid SUBMIT is reported and a later valid one wins" do
    stub_lms(["RLM.submit(%{wrong: 1})", "RLM.submit(%{answer: \"ok\"})"])

    pred = run(@inputs)

    first = hd(pred.fields.trajectory).output
    assert first =~ "[Error] SUBMIT"
    assert first =~ "answer"
    assert pred.fields.answer == "ok"
  end

  test "a malformed SUBMIT is reported and a later valid one wins" do
    stub_lms([
      "RLM.submit([1])",
      "RLM.submit(%{1 => 2})",
      "RLM.submit([{:answer, 42} | 0])",
      "RLM.submit(Date.new!(2020, 1, 1))",
      "RLM.submit(%{answer: \"ok\"})"
    ])

    pred = run(@inputs)

    assert [_, _, _, _, _] = pred.fields.trajectory

    for step <- Enum.take(pred.fields.trajectory, 4) do
      assert step.output =~ "[Error] SUBMIT"
    end

    assert pred.fields.answer == "ok"
  end

  test "a small max_output_chars keeps the SUBMIT error marker" do
    stub_lms(["RLM.submit(%{wrong: 1})", "RLM.submit(%{answer: \"ok\"})"])

    pred = run(@inputs, max_output_chars: 5)

    assert hd(pred.fields.trajectory).output =~ "[Error] SUBMIT: "
  end

  test "max_iters: 0 goes straight to the extract step" do
    stub_lms(["RLM.submit(%{answer: \"never\"})"])

    pred = run(@inputs, max_iters: 0)

    assert pred.fields.answer == "extracted"
    assert pred.fields.trajectory == []
  end

  test "SUBMIT accepts string keys" do
    stub_lms([~s|RLM.submit(%{"answer" => "ok"})|])

    assert run(@inputs).fields.answer == "ok"
  end

  test "running out of max_iters uses the extract step" do
    stub_lms(["IO.puts(1)", "IO.puts(2)"])

    pred = run(@inputs, max_iters: 2)

    assert pred.fields.answer == "extracted"
    assert length(pred.fields.trajectory) == 2
  end

  test "a sub-LM call that outlives the step timeout" do
    stub_lms(
      ["x = 5", "RLM.llm_query(\"slow\")", "RLM.submit(%{answer: Integer.to_string(x)})"],
      fn _ ->
        Process.sleep(1_000)
        {:ok, "late", %Dsxir.Cost{calls: 1}}
      end
    )

    pred = run(@inputs, exec_timeout: 200)

    assert Enum.at(pred.fields.trajectory, 1).output =~ "[Error] timeout"
    assert pred.fields.answer == "5"
  end

  test "unfenced and empty code run as is" do
    stub_lms(["IO.puts(\"plain\")", "", "RLM.submit(%{answer: \"ok\"})"])

    pred = run(@inputs)

    [plain, empty, _] = pred.fields.trajectory
    assert plain.output =~ "plain"
    assert empty.output =~ "=> nil"
    assert pred.fields.answer == "ok"
  end

  test "Cost.track counts root and sub-LM calls" do
    stub_lms(["s = RLM.llm_query(\"a\")", "RLM.submit(%{answer: s})"])

    {_pred, cost} = Dsxir.Cost.track(fn -> run(@inputs) end)

    assert cost.calls == 3
  end

  test "the bridge is cleaned up when the root LM raises" do
    stub(Dsxir.LM.Sycophant, :generate_text, fn _cfg, _msgs, _opts ->
      {:error, %RuntimeError{message: "boom"}}
    end)

    assert_raise RuntimeError, "boom", fn -> run(@inputs) end
    assert :ets.info(:dsxir_rlm_calls, :size) == 0
  end

  test "declares its augmented outputs and runtime opts" do
    assert RLM.augmented_outputs(BookQA) == [:trajectory]
    assert RLM.runtime_opts() == [:max_iters, :max_llm_calls, :max_output_chars]
  end
end
