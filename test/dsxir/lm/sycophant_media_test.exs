defmodule Dsxir.LM.SycophantMediaTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.LM.Sycophant, as: Impl
  alias Sycophant.Message.Content

  setup :set_mimic_from_context

  test "generate_text converts mixed text and inline image content" do
    expect(Sycophant, :generate_text, fn _, messages, _ ->
      assert [
               %Sycophant.Message{
                 content: [
                   %Content.Text{text: "see "},
                   %Content.Image{data: "AAEC", media_type: "image/png"},
                   %Content.Text{text: " now"}
                 ]
               }
             ] = messages

      {:ok, %Sycophant.Response{text: "ok", context: %Sycophant.Context{messages: []}}}
    end)

    content = ["see ", %Dsxir.Image{data: <<0, 1, 2>>, media_type: "image/png"}, " now"]

    assert {:ok, "ok", _} =
             Impl.generate_text([model: "m"], [%{role: :user, content: content}], [])
  end

  test "generate_text converts URL images and all document sources" do
    expect(Sycophant, :generate_text, fn _, messages, _ ->
      assert [
               %Sycophant.Message{
                 content: [
                   %Content.Image{url: "https://example.test/image", media_type: "image/png"},
                   %Content.Document{data: "AAEC", media_type: "application/pdf", name: "a.pdf"},
                   %Content.Document{
                     url: "https://example.test/doc",
                     media_type: "application/pdf",
                     name: "b.pdf"
                   },
                   %Content.Document{
                     file_id: "file-123",
                     media_type: "application/pdf",
                     name: "c.pdf"
                   }
                 ]
               }
             ] = messages

      {:ok, %Sycophant.Response{text: "ok", context: %Sycophant.Context{messages: []}}}
    end)

    content = [
      %Dsxir.Image{url: "https://example.test/image", media_type: "image/png"},
      %Dsxir.File{data: <<0, 1, 2>>, media_type: "application/pdf", filename: "a.pdf"},
      %Dsxir.File{
        url: "https://example.test/doc",
        media_type: "application/pdf",
        filename: "b.pdf"
      },
      %Dsxir.File{file_id: "file-123", media_type: "application/pdf", filename: "c.pdf"}
    ]

    assert {:ok, "ok", _} =
             Impl.generate_text([model: "m"], [%{role: :user, content: content}], [])
  end

  test "passes native content parts through unchanged" do
    part = %Content.Text{text: "hi"}

    expect(Sycophant, :generate_text, fn "m", [%Sycophant.Message{content: [^part]}], _ ->
      {:ok, %Sycophant.Response{text: "ok", context: %Sycophant.Context{messages: []}}}
    end)

    assert {:ok, "ok", _} =
             Impl.generate_text([model: "m"], [%{role: :user, content: [part]}], [])
  end

  test "generate_object converts media content" do
    expect(Sycophant, :generate_object, fn _, messages, _, _ ->
      assert [%Sycophant.Message{content: [%Content.Image{url: "https://example.test/image"}]}] =
               messages

      {:ok, %Sycophant.Response{object: %{}, context: %Sycophant.Context{messages: []}}}
    end)

    content = [%Dsxir.Image{url: "https://example.test/image"}]

    assert {:ok, %{}, _} =
             Impl.generate_object(
               [model: "m"],
               [%{role: :user, content: content}],
               Zoi.map(%{}),
               []
             )
  end

  test "streaming generate_text converts media content and invokes the sink" do
    parent = self()

    expect(Sycophant, :generate_text, fn _, messages, opts ->
      assert [%Sycophant.Message{content: [%Content.Document{file_id: "file-123"}]}] = messages
      Keyword.fetch!(opts, :stream).(%Sycophant.StreamChunk{type: :text_delta, data: "ok"})
      {:ok, %Sycophant.Response{text: "ok", context: %Sycophant.Context{messages: []}}}
    end)

    content = [%Dsxir.File{file_id: "file-123"}]

    assert {:ok, "ok", _} =
             Impl.generate_text([model: "m"], [%{role: :user, content: content}],
               stream: fn chunk -> send(parent, chunk) end
             )

    assert_receive %Dsxir.LM.StreamChunk{type: :text_delta, data: "ok"}
  end
end
