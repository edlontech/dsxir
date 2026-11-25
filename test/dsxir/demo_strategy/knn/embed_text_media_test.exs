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
end
