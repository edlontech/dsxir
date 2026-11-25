defmodule Dsxir.Adapter.JsonMediaTest do
  use ExUnit.Case, async: true

  alias Dsxir.Adapter.Json

  @img Dsxir.Image.from_binary("png-bytes", "image/png")
  @img2 Dsxir.Image.new("https://example.com/2.png")

  defp user_content(messages), do: messages |> List.last() |> Map.fetch!(:content)

  test "places an image right after its label" do
    sig = Dsxir.Signature.from_string!("photo: image, question -> answer")

    [%{role: :system, content: system}, %{role: :user} = user] =
      Json.format(sig, %{photo: @img, question: "q"}, [], [])

    assert is_binary(system)
    assert user.content == ["photo: ", @img, "\nquestion: q"]
  end

  test "renders a labeled demo image inside the examples section before the live image" do
    sig = Dsxir.Signature.from_string!("photo: image, question -> answer")

    demo = %Dsxir.Demo{
      kind: :labeled,
      example: Dsxir.Example.new(%{photo: @img2, question: "dq", answer: "da"})
    }

    content = sig |> Json.format(%{photo: @img, question: "q"}, [demo], []) |> user_content()

    assert content == [
             "Examples:\n\nphoto: ",
             @img2,
             "\nquestion: dq\nanswer: da\n\nNow your turn:\n\nphoto: ",
             @img,
             "\nquestion: q"
           ]
  end

  test "text_only_with_demos_is_binary" do
    sig = Dsxir.Signature.from_string!("question -> answer")
    demos = [%{question: "q1", answer: "a1"}, %{question: "q2", answer: "a2"}]

    content = sig |> Json.format(%{question: "q"}, demos, []) |> user_content()

    assert content ==
             "Examples:\n\nquestion: q1\nanswer: a1\n\nquestion: q2\nanswer: a2\n\n" <>
               "Now your turn:\n\nquestion: q"
  end

  test "an empty rendered demo adds no examples wrapper, two keep their separator" do
    sig = %Dsxir.Signature.Compiled{}

    assert sig |> Json.format(%{}, [%{}], []) |> user_content() == ""

    assert sig |> Json.format(%{}, [%{}, %{}], []) |> user_content() ==
             "Examples:\n\n\n\n\n\nNow your turn:\n\n"
  end
end
