defmodule Dsxir.ImageTest do
  use ExUnit.Case, async: true

  test "inline images retain raw bytes and reject empty data" do
    bytes = <<0, 255, 42>>
    assert %{data: ^bytes, media_type: "image/png"} = Dsxir.Image.from_binary(bytes, "image/png")
    assert_raise ArgumentError, fn -> Dsxir.Image.from_binary(<<>>, "image/png") end
    assert_raise ArgumentError, fn -> Dsxir.Image.from_binary("data", "") end
  end

  test "reads paths, detects media types and reports errors" do
    path = Path.join(System.tmp_dir!(), "dsxir-image-#{System.unique_integer([:positive])}.PNG")

    png =
      <<137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8,
        4, 0, 0, 0, 181, 28, 12, 2, 0, 0, 0, 11, 73, 68, 65, 84, 120, 218, 99, 252, 255, 31, 0, 3,
        3, 2, 0, 239, 162, 167, 91, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130>>

    File.write!(path, png)
    on_exit(fn -> File.rm(path) end)
    assert {:ok, image} = Dsxir.Image.from_path(path)
    assert %{data: ^png, media_type: "image/png"} = image
    assert Dsxir.Media.valid?(image)
    assert Dsxir.Media.valid?(Dsxir.Image.from_path!(path))

    assert {:ok, %{media_type: "custom/type"}} =
             Dsxir.Image.from_path(path, media_type: "custom/type")

    assert {:error, :enoent} = Dsxir.Image.from_path(path <> ".png")
    assert_raise File.Error, fn -> Dsxir.Image.from_path!(path <> ".png") end
    unknown = path <> ".unknown"
    File.write!(unknown, "data")
    on_exit(fn -> File.rm(unknown) end)
    assert {:error, :unknown_media_type} = Dsxir.Image.from_path(unknown)
    assert_raise ArgumentError, fn -> Dsxir.Image.from_path!(unknown) end
  end

  test "empty paths return a file error" do
    path = Path.join(System.tmp_dir!(), "dsxir-empty-#{System.unique_integer([:positive])}.png")
    File.write!(path, <<>>)
    on_exit(fn -> File.rm(path) end)

    unknown = path <> ".unknown"
    File.write!(unknown, <<>>)
    on_exit(fn -> File.rm(unknown) end)

    assert {:error, :einval} = Dsxir.Image.from_path(path)
    assert {:error, :einval} = Dsxir.Image.from_path(unknown)
    assert_raise File.Error, fn -> Dsxir.Image.from_path!(path) end
  end
end
