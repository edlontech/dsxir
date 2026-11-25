defmodule Dsxir.FileTest do
  use ExUnit.Case, async: true

  test "constructs files from exactly one source" do
    assert %{url: "u"} = Dsxir.File.new(url: "u")
    assert %{file_id: "f"} = Dsxir.File.new(file_id: "f")
    assert_raise ArgumentError, fn -> Dsxir.File.new([]) end
    assert_raise ArgumentError, fn -> Dsxir.File.new(url: "u", file_id: "f") end
    assert_raise ArgumentError, fn -> Dsxir.File.from_binary(<<>>, "application/pdf") end
    assert_raise ArgumentError, fn -> Dsxir.File.from_binary("data", "") end

    assert %{data: "pdf", filename: "a.pdf"} =
             Dsxir.File.from_binary("pdf", "application/pdf", filename: "a.pdf")
  end

  test "reads files and preserves the basename" do
    path = Path.join(System.tmp_dir!(), "dsxir-file-#{System.unique_integer([:positive])}.pdf")
    File.write!(path, "pdf")
    on_exit(fn -> File.rm(path) end)

    assert {:ok, file} = Dsxir.File.from_path(path)
    assert %{data: "pdf", media_type: "application/pdf", filename: filename} = file
    assert Dsxir.Media.valid?(file)
    assert Dsxir.Media.valid?(Dsxir.File.from_path!(path))

    assert filename == Path.basename(path)
    assert %{media_type: "other/type"} = Dsxir.File.from_path!(path, media_type: "other/type")
    assert {:error, :enoent} = Dsxir.File.from_path(path <> ".pdf")
    assert_raise File.Error, fn -> Dsxir.File.from_path!(path <> ".pdf") end
    unknown = path <> ".unknown"
    File.write!(unknown, "file")
    on_exit(fn -> File.rm(unknown) end)
    assert {:error, :unknown_media_type} = Dsxir.File.from_path(unknown)
    assert_raise ArgumentError, fn -> Dsxir.File.from_path!(unknown) end
  end

  test "empty paths return a file error" do
    path = Path.join(System.tmp_dir!(), "dsxir-empty-#{System.unique_integer([:positive])}.pdf")
    File.write!(path, <<>>)
    on_exit(fn -> File.rm(path) end)

    unknown = path <> ".unknown"
    File.write!(unknown, <<>>)
    on_exit(fn -> File.rm(unknown) end)

    assert {:error, :einval} = Dsxir.File.from_path(path)
    assert {:error, :einval} = Dsxir.File.from_path(unknown)
    assert_raise File.Error, fn -> Dsxir.File.from_path!(path) end
  end
end
