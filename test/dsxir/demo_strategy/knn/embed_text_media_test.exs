defmodule Dsxir.DemoStrategy.KNN.EmbedTextMediaTest do
  use ExUnit.Case, async: true

  alias Dsxir.DemoStrategy.KNN.EmbedText

  test "renders media as placeholders instead of embedding bytes" do
    image = %Dsxir.Image{data: "bytes", media_type: "image/png"}
    file = %Dsxir.File{data: "pdf", media_type: "application/pdf", filename: "report.pdf"}

    assert EmbedText.render(%{photo: image, q: "x"}, :all) ==
             "photo: <image image/png>\nq: x\n"

    assert EmbedText.render(%{media: [image, file]}, :all) ==
             "media: <image image/png> <file application/pdf report.pdf>\n"
  end

  test "mixed lists render media as placeholders and never encode media bytes" do
    image = %Dsxir.Image{data: "secret image bytes", media_type: "image/png"}

    text = EmbedText.render(%{pages: [image, "x"]}, :all)

    assert text =~ "<image image/png>"
    refute text =~ Base.encode64("secret image bytes")
    refute text =~ "secret image bytes"
    assert EmbedText.render(%{tags: ["a", 1]}, :all) == ~s(tags: ["a",1]\n)
  end
end
