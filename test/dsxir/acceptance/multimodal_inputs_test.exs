defmodule Dsxir.Acceptance.MultimodalInputsTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Sycophant.Message.Content

  defmodule PhotoSignature do
    use Dsxir.Signature

    signature do
      input :photo, Dsxir.Image
      input :question, :string
      output :answer, :string
    end
  end

  defmodule PhotoProgram do
    use Dsxir.Module

    predictor :answer, Dsxir.Predictor.Predict, signature: PhotoSignature

    def forward(program, inputs), do: call(program, :answer, inputs)
  end

  setup :set_mimic_from_context

  setup do
    expect(Sycophant, :generate_text, fn _, messages, _ ->
      assert Enum.any?(messages, fn
               %Sycophant.Message{
                 role: :user,
                 content: [
                   %Content.Text{},
                   %Content.Image{data: "AAEC", media_type: "image/png"},
                   %Content.Text{}
                 ]
               } ->
                 true

               _ ->
                 false
             end)

      {:ok,
       %Sycophant.Response{
         text: "[[ ## answer ## ]]\na cat",
         context: %Sycophant.Context{messages: []}
       }}
    end)

    {:ok,
     inputs: %{
       photo: Dsxir.Image.from_binary(<<0, 1, 2>>, "image/png"),
       question: "What is pictured?"
     }}
  end

  test "DSL program sends an image to Sycophant", %{inputs: inputs} do
    Dsxir.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fn ->
      {_, prediction} = PhotoProgram.forward(Dsxir.Program.new(PhotoProgram), inputs)
      assert prediction[:answer] == "a cat"
    end)
  end

  test "string signature sends an image to Sycophant", %{inputs: inputs} do
    signature = Dsxir.Signature.from_string!("photo: image, question: str -> answer: str")

    Dsxir.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fn ->
      {_, prediction} =
        Dsxir.Predictor.Predict.forward(%Dsxir.Program.State{}, signature, inputs, [])

      assert prediction[:answer] == "a cat"
    end)
  end

  test "runtime program sends an image after artifact JSON round-trip", %{inputs: inputs} do
    payload = %{
      "id" => "photo",
      "inputs" => [
        %{"name" => "photo", "type" => "image"},
        %{"name" => "question", "type" => "str"}
      ],
      "outputs" => [%{"name" => "answer", "type" => "str"}],
      "nodes" => [
        %{
          "name" => "answer",
          "impl" => "Elixir.Dsxir.Predictor.Predict",
          "signature" => %{
            "fields" => [
              %{"name" => "photo", "type" => "image", "kind" => "input"},
              %{"name" => "question", "type" => "str", "kind" => "input"},
              %{"name" => "answer", "type" => "str", "kind" => "output"}
            ]
          }
        }
      ],
      "edges" => [
        %{"from" => ["program_input", "photo"], "to" => ["node", "answer", "photo"]},
        %{"from" => ["program_input", "question"], "to" => ["node", "answer", "question"]},
        %{"from" => ["node", "answer", "answer"], "to" => ["program_output", "answer"]}
      ]
    }

    {:ok, runtime} = Dsxir.RuntimeProgram.from_map(payload)

    restored =
      runtime
      |> Dsxir.RuntimeProgram.to_artifact_blob()
      |> Jason.encode!()
      |> Jason.decode!()
      |> Dsxir.RuntimeProgram.from_artifact_blob()

    Dsxir.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fn ->
      {_, prediction} = Dsxir.Program.forward(Dsxir.Program.from_runtime(restored), inputs)
      assert prediction[:answer] == "a cat"
    end)
  end
end
