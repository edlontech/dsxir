defmodule Dsxir.LM.ReqLLMMediaTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.LM.ReqLLM, as: Impl
  alias ReqLLM.Message.ContentPart

  setup :set_mimic_from_context

  test "converts mixed text and raw image bytes while preserving plain text messages" do
    bytes = <<0, 255, 42>>

    messages = [
      %{role: :system, content: "plain"},
      %{
        role: :user,
        content: ["see ", %Dsxir.Image{data: bytes, media_type: "image/png"}, " now"]
      }
    ]

    expect(ReqLLM, :generate_text, fn "m", converted, _ ->
      assert converted == [
               %{role: :system, content: "plain"},
               %{
                 role: :user,
                 content: [
                   ContentPart.text("see "),
                   ContentPart.image(bytes, "image/png"),
                   ContentPart.text(" now")
                 ]
               }
             ]

      {:error, :test}
    end)

    assert {:error, _} = Impl.generate_text([model: "m"], messages, [])
  end

  test "converts image URLs, inline files and file IDs with defaults" do
    parts = [
      %Dsxir.Image{url: "https://example.test/image.png"},
      %Dsxir.File{data: <<0, 255>>, filename: "doc.txt", media_type: "text/plain"},
      %Dsxir.File{data: "raw"},
      %Dsxir.File{file_id: "id", media_type: "text/plain"},
      %Dsxir.File{file_id: "default"}
    ]

    expect(ReqLLM, :generate_text, fn "m", [%{content: converted}], _ ->
      assert converted == [
               ContentPart.image_url("https://example.test/image.png"),
               ContentPart.file(<<0, 255>>, "doc.txt", "text/plain"),
               ContentPart.file("raw", "file", "application/octet-stream"),
               ContentPart.file_id("id", "text/plain"),
               ContentPart.file_id("default", "application/pdf")
             ]

      {:error, :test}
    end)

    assert {:error, _} = Impl.generate_text([model: "m"], [%{role: :user, content: parts}], [])
  end

  test "passes loose maps and native content parts through unchanged" do
    parts = [%{type: :text, text: "hello"}, ContentPart.text("native")]
    messages = [%{role: :user, content: parts}]

    expect(ReqLLM, :generate_text, fn "m", ^messages, _ -> {:error, :test} end)

    assert {:error, _} = Impl.generate_text([model: "m"], messages, [])
  end

  test "rejects URL files before calling ReqLLM" do
    url = "https://example.test/file.pdf"
    reject(ReqLLM, :generate_text, 3)

    error =
      assert_raise Dsxir.Errors.Invalid.Configuration, fn ->
        Impl.generate_text([model: "m"], [%{role: :user, content: [%Dsxir.File{url: url}]}], [])
      end

    assert %{key: :file, value: ^url, reason: :url_file_unsupported} = error
  end

  test "converts messages for object generation and streaming" do
    messages = [%{role: :user, content: [%Dsxir.Image{url: "https://example.test/image.png"}]}]

    expected = [
      %{role: :user, content: [ContentPart.image_url("https://example.test/image.png")]}
    ]

    schema = Zoi.object(%{answer: Zoi.string()})

    expect(ReqLLM, :generate_object, fn "m", ^expected, ^schema, _ -> {:error, :test} end)
    assert {:error, _} = Impl.generate_object([model: "m"], messages, schema, [])

    expect(ReqLLM, :stream_text, fn "m", ^expected, _ -> {:error, :test} end)
    assert {:error, _} = Impl.generate_text([model: "m"], messages, stream: fn _ -> :ok end)
  end
end
