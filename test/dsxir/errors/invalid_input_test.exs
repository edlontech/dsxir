defmodule Dsxir.Errors.InvalidInputTest do
  use ExUnit.Case, async: true

  test "invalid_input_message_is_redacted" do
    bytes = String.duplicate("secret-media-bytes", 100)
    image = Dsxir.Image.from_binary(bytes, "image/png")
    error = struct(Dsxir.Errors.Invalid.Input, field: :photo, expected: Dsxir.Image, value: image)

    for text <- [Exception.message(error), inspect(error), inspect(image)] do
      refute text =~ bytes
      refute text =~ Base.encode64(bytes)
    end

    for text <- [Exception.message(error), inspect(error)] do
      assert text =~ "photo"
      assert text =~ "Dsxir.Image"
    end

    assert inspect(image) =~ ~r/#Dsxir.Image<image\/png \d+\.\dKB>/
    assert inspect(Dsxir.Image.new("https://x/y.png")) =~ "https://x/y.png"
    file = Dsxir.File.from_binary(bytes, "application/pdf", filename: "report.pdf")
    assert inspect(file) =~ "application/pdf"
    assert inspect(file) =~ "report.pdf"
    assert inspect(file) =~ "KB"
    refute inspect(file) =~ bytes
  end

  test "malformed media metadata cannot expose inline data during inspection" do
    bytes = "sensitive-inline-media"

    for media <- [
          %Dsxir.Image{data: bytes, media_type: %{}},
          %Dsxir.File{data: bytes, filename: %{}}
        ] do
      error = struct(Dsxir.Errors.Invalid.Input, field: :file, expected: Dsxir.File, value: media)

      for text <- [inspect(media), inspect(error), Exception.message(error)] do
        refute text =~ bytes
        refute text =~ Base.encode64(bytes)
        refute text =~ "Inspect.Error"
      end
    end
  end
end
