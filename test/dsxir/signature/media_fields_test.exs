defmodule Dsxir.Signature.MediaFieldsTest do
  use ExUnit.Case, async: true

  test "DSL signatures accept media inputs" do
    defmodule MediaInputs do
      use Dsxir.Signature

      signature do
        input :photo, Dsxir.Image
        input :pages, {:list, Dsxir.File}
        output :answer, :string
      end
    end

    assert [photo, pages] = Dsxir.Signature.Runtime.inputs(MediaInputs)
    assert Dsxir.Media.media_field?(photo)
    assert Dsxir.Media.media_field?(pages)
  end

  test "DSL signatures reject media outputs" do
    error =
      assert_raise Dsxir.Errors.Invalid.Signature, fn ->
        defmodule MediaOutput do
          use Dsxir.Signature

          signature do
            input :q, :string
            output :img, Dsxir.Image
          end
        end
      end

    assert error.reason == {:media_output_unsupported, Dsxir.Image}
  end

  test "string signatures reject media outputs" do
    assert {:error, {:media_output_unsupported, "image"}} =
             Dsxir.Signature.from_string("q: str -> img: image")

    assert {:error, {:media_output_unsupported, "list[image]"}} =
             Dsxir.Signature.from_string("q -> imgs: list[image]")
  end

  test "string signatures accept media inputs" do
    assert {:ok, signature} =
             Dsxir.Signature.from_string("photo: image, pages: list[file] -> answer: str")

    assert [photo, pages, _answer] = signature.fields
    assert photo.type == "image"
    assert Dsxir.Media.media_field?(photo)
    assert Dsxir.Media.media_field?(pages)
  end
end
