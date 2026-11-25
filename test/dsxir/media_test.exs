defmodule Dsxir.MediaTest do
  use ExUnit.Case, async: true
  alias Dsxir.Media
  alias Dsxir.Signature.Field

  test "recognizes media values and validates their source" do
    image = Dsxir.Image.from_binary("x", "image/png")
    file = Dsxir.File.new(file_id: "f")
    assert Media.media?(image)
    assert Media.media?([image, file])
    refute Media.media?([])
    refute Media.media?([image, "x"])
    refute Media.media?([image | :tail])
    refute Media.media?("x")

    for bad <- [
          %Dsxir.Image{},
          %Dsxir.Image{data: "x", url: "y"},
          %Dsxir.File{},
          %Dsxir.Image{data: ""}
        ] do
      refute Media.valid?(bad)
    end

    for good <- [
          image,
          file,
          Dsxir.Image.new("https://x/y.png"),
          Dsxir.File.from_binary("x", "application/pdf"),
          Dsxir.File.new(url: "u")
        ] do
      assert Media.valid?(good)
    end
  end

  test "recognizes media schemas and expected types" do
    image = %Field{zoi: Zoi.struct(Dsxir.Image)}
    files = %Field{zoi: Zoi.list(Zoi.struct(Dsxir.File))}
    assert Media.media_field?(image)
    assert Media.media_field?(files)
    refute Media.media_field?(%Field{zoi: Zoi.string()})
    assert Media.expected_type(image) == Dsxir.Image
    assert Media.expected_type(files) == {:list, Dsxir.File}
  end

  test "uppercase_extension_detected" do
    assert Media.media_type_for("PHOTO.JPG") == {:ok, "image/jpeg"}

    for {ext, type} <- [
          {"png", "image/png"},
          {"jpg", "image/jpeg"},
          {"jpeg", "image/jpeg"},
          {"gif", "image/gif"},
          {"webp", "image/webp"},
          {"pdf", "application/pdf"},
          {"csv", "text/csv"},
          {"txt", "text/plain"},
          {"md", "text/markdown"},
          {"html", "text/html"},
          {"json", "application/json"}
        ] do
      assert Media.media_type_for("file." <> ext) == {:ok, type}
    end

    assert Media.media_type_for("file.unknown") == :error
  end

  test "tagged JSON round trips and list decoding preserves untagged values" do
    values = [
      Dsxir.Image.from_binary(<<0, 255>>, "image/png"),
      Dsxir.Image.new("https://x/y.png"),
      Dsxir.File.from_binary("pdf", "application/pdf", filename: "report.pdf"),
      Dsxir.File.new(file_id: "file-1")
    ]

    assert Jason.decode!(Jason.encode!(hd(values))) == %{
             "__dsxir_media__" => "image",
             "data" => "AP8=",
             "media_type" => "image/png"
           }

    assert Jason.decode!(Jason.encode!(Enum.at(values, 1))) == %{
             "__dsxir_media__" => "image",
             "url" => "https://x/y.png"
           }

    assert Jason.decode!(Jason.encode!(Enum.at(values, 3))) == %{
             "__dsxir_media__" => "file",
             "file_id" => "file-1"
           }

    assert Jason.decode!(Jason.encode!(Enum.at(values, 2))) == %{
             "__dsxir_media__" => "file",
             "data" => "cGRm",
             "media_type" => "application/pdf",
             "filename" => "report.pdf"
           }

    for value <- values do
      encoded = Jason.encode!(value)
      decoded = Jason.decode!(encoded)
      assert decoded["__dsxir_media__"] in ["image", "file"]
      refute Map.has_key?(decoded, "url") and is_nil(decoded["url"])
      assert Media.decode(decoded) == value
    end

    assert Media.decode([
             Jason.decode!(Jason.encode!(hd(values))),
             "plain",
             %{"other" => "value"}
           ]) == [hd(values), "plain", %{"other" => "value"}]
  end

  test "formats placeholders" do
    assert Media.placeholder(Dsxir.Image.from_binary("x", "image/png")) == "<image image/png>"
    assert Media.placeholder(Dsxir.Image.new("https://x/y.png")) == "<image https://x/y.png>"

    assert Media.placeholder(
             Dsxir.File.from_binary("x", "application/pdf", filename: "report.pdf")
           ) == "<file application/pdf report.pdf>"
  end

  test "data URLs are redacted in placeholders and inspect output" do
    url = "data:image/png;base64," <> Base.encode64("secret")
    image = Dsxir.Image.new(url)
    file = Dsxir.File.new(url: "data:application/pdf;base64,QUJD")

    assert image.url == url
    assert Media.placeholder(image) == "<image data:image/png;base64,...>"
    assert Media.placeholder(file) == "<file data:application/pdf;base64,...>"
    assert inspect(image) == "#Dsxir.Image<data:image/png;base64,...>"
    refute inspect(file) =~ "QUJD"

    upper = Dsxir.Image.new("DATA:image/png;base64," <> Base.encode64("secret"))
    assert Media.placeholder(upper) == "<image DATA:image/png;base64,...>"
    refute inspect(upper) =~ Base.encode64("secret")
  end
end
