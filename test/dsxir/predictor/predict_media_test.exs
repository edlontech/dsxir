defmodule Dsxir.Predictor.PredictMediaTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Predictor.Predict

  defmodule PhotoSignature do
    use Dsxir.Signature

    signature do
      input :photo, Dsxir.Image
      output :answer, :string
    end
  end

  setup :set_mimic_from_context

  test "rejects non-image inputs before calling the LM and stamps the path" do
    parent = self()
    handler_id = {__MODULE__, :invalid_input}
    on_exit(fn -> :telemetry.detach(handler_id) end)

    :telemetry.attach(
      handler_id,
      Dsxir.Telemetry.predictor_exception(),
      &Dsxir.Test.TelemetryHandler.forward/4,
      %{parent: parent, tag: :invalid_input}
    )

    stub(Dsxir.LM.Sycophant, :generate_text, fn _, _, _ ->
      send(parent, :lm_called)
      {:ok, "[[ ## answer ## ]]\nok", Dsxir.LM.empty_usage()}
    end)

    signature = Dsxir.Signature.from_string!("photo: image, question: str -> answer: str")

    Dsxir.Settings.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fn ->
      error =
        assert_raise Dsxir.Errors.Invalid.Input, fn ->
          Predict.forward(
            %Dsxir.Program.State{},
            signature,
            %{photo: "not an image", question: "q"},
            path: [:run, :extract]
          )
        end

      assert %Dsxir.Errors.Invalid.Input{
               field: :photo,
               expected: Dsxir.Image,
               value: "not an image",
               path: [:run, :extract]
             } = error
    end)

    refute_received :lm_called

    assert_receive {:invalid_input, _, _,
                    %{
                      reason: %Dsxir.Errors.Invalid.Input{path: [:run, :extract]},
                      error_class: :invalid
                    }}
  end

  test "rejects invalid structs, wrong media types, and mixed image lists" do
    image = Dsxir.Image.new("https://example.com/image.png")
    photo = Dsxir.Signature.from_string!("photo: image -> answer: str")
    pages = Dsxir.Signature.from_string!("pages: list[image] -> answer: str")
    file = Dsxir.Signature.from_string!("document: file -> answer: str")

    for {signature, inputs, field, expected, value} <- [
          {photo, %{photo: %Dsxir.Image{}}, :photo, Dsxir.Image, %Dsxir.Image{}},
          {photo, %{photo: %Dsxir.File{url: "https://example.com/f"}}, :photo, Dsxir.Image,
           %Dsxir.File{url: "https://example.com/f"}},
          {pages, %{pages: [image, "x"]}, :pages, {:list, Dsxir.Image}, [image, "x"]},
          {pages, %{pages: [image | :invalid_tail]}, :pages, {:list, Dsxir.Image},
           [image | :invalid_tail]},
          {file, %{document: %Dsxir.File{}}, :document, Dsxir.File, %Dsxir.File{}},
          {PhotoSignature, %{photo: "x"}, :photo, Dsxir.Image, "x"}
        ] do
      error =
        assert_raise Dsxir.Errors.Invalid.Input, fn ->
          Predict.forward(%Dsxir.Program.State{}, signature, inputs, [])
        end

      assert %Dsxir.Errors.Invalid.Input{field: ^field, expected: ^expected, value: ^value} =
               error
    end
  end

  test "empty_media_list_is_accepted" do
    parent = self()

    expect(Dsxir.LM.Sycophant, :generate_text, fn _, messages, _ ->
      send(parent, {:messages, messages})
      {:ok, "[[ ## answer ## ]]\nok", Dsxir.LM.empty_usage()}
    end)

    signature = Dsxir.Signature.from_string!("pages: list[image] -> answer: str")

    Dsxir.Settings.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fn ->
      {_, prediction} = Predict.forward(%Dsxir.Program.State{}, signature, %{pages: []}, [])
      assert prediction[:answer] == "ok"
    end)

    assert_receive {:messages, messages}
    assert Enum.any?(messages, &(&1.role == :user and &1.content =~ "[]"))
  end

  test "Chat to Json fallback preserves image input" do
    parent = self()
    image = Dsxir.Image.new("https://example.com/image.png")
    signature = Dsxir.Signature.from_string!("photo: image, question: str -> answer: str")

    expect(Dsxir.LM.Sycophant, :generate_text, fn _, _, _ ->
      {:ok, "unparseable", Dsxir.LM.empty_usage()}
    end)

    expect(Dsxir.LM.Sycophant, :generate_object, fn _, messages, _, _ ->
      send(parent, {:messages, messages})
      {:ok, %{answer: "ok"}, Dsxir.LM.empty_usage()}
    end)

    Dsxir.Settings.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fn ->
      {_, prediction} =
        Predict.forward(%Dsxir.Program.State{}, signature, %{photo: image, question: "q"}, [])

      assert prediction[:answer] == "ok"
    end)

    assert_receive {:messages, messages}

    assert Enum.any?(messages, fn
             %{role: :user, content: content} when is_list(content) -> image in content
             _ -> false
           end)
  end

  test "does not validate non-media inputs" do
    parent = self()

    expect(Dsxir.LM.Sycophant, :generate_text, fn _, messages, _ ->
      send(parent, {:messages, messages})
      {:ok, "[[ ## answer ## ]]\nok", Dsxir.LM.empty_usage()}
    end)

    signature = Dsxir.Signature.from_string!("question: str -> answer: str")

    Dsxir.Settings.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fn ->
      {_, prediction} = Predict.forward(%Dsxir.Program.State{}, signature, %{question: 42}, [])
      assert prediction[:answer] == "ok"
    end)

    assert_receive {:messages, messages}
    assert Enum.any?(messages, &(&1.role == :user and &1.content =~ "42"))
  end
end
