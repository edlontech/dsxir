defmodule Dsxir.Adapter.ContentTest do
  use ExUnit.Case, async: true

  alias Dsxir.Adapter.Content

  @img Dsxir.Image.from_binary("png-bytes", "image/png")
  @doc_file %Dsxir.File{file_id: "file-1"}

  describe "join/1" do
    test "flattens text-only segments into one binary" do
      assert Content.join(["a", ["b", "c"], "d"]) == "abcd"
    end

    test "keeps media in place and merges adjacent binaries" do
      assert Content.join(["a", @img, "b", "c"]) == ["a", @img, "bc"]
    end

    test "returns an empty binary for no segments" do
      assert Content.join([]) == ""
    end
  end

  describe "render_value/1" do
    test "passes media through as a part" do
      assert Content.render_value(@img) == [@img]
      assert Content.render_value(@doc_file) == [@doc_file]
    end

    test "renders a media list item by item separated by newlines" do
      assert Content.render_value([@img, @doc_file]) == [@img, "\n", @doc_file]
    end

    test "empty_list_renders_as_json" do
      assert Content.render_value([]) == ["[]"]
    end

    test "JSON-encodes non-media values and passes binaries through" do
      assert Content.render_value("q") == ["q"]
      assert Content.render_value(%{a: 1}) == [~s({"a":1})]
      assert Content.render_value([1, 2]) == ["[1,2]"]
    end

    test "raises Invalid.Input for invalid media" do
      error =
        assert_raise Dsxir.Errors.Invalid.Input, fn -> Content.render_value(%Dsxir.Image{}) end

      assert error.expected == :valid_media
    end
  end
end
