defmodule Dsxir.Adapter.ChatMediaTest do
  use ExUnit.Case, async: true

  alias Dsxir.Adapter.Chat
  alias Dsxir.Primitives.History

  defmodule HistorySig do
    use Dsxir.Signature

    signature do
      input :history, Dsxir.Primitives.History
      input :user_question, :string

      output :answer, :string
    end
  end

  defmodule HistoryPhotoSig do
    use Dsxir.Signature

    signature do
      input :history, Dsxir.Primitives.History
      input :photo, Dsxir.Image

      output :answer, :string
    end
  end

  @img Dsxir.Image.from_binary("png-bytes", "image/png")
  @img2 Dsxir.Image.new("https://example.com/2.png")

  defp user_content(messages), do: messages |> List.last() |> Map.fetch!(:content)

  test "places an image right after its marker" do
    sig = Dsxir.Signature.from_string!("photo: image, question -> answer")

    [%{role: :system, content: system}, %{role: :user} = user] =
      Chat.format(sig, %{photo: @img, question: "q"}, [], [])

    assert is_binary(system)
    assert user.content == ["[[ ## photo ## ]]\n", @img, "\n[[ ## question ## ]]\nq"]
  end

  test "renders a list of images item by item" do
    sig = Dsxir.Signature.from_string!("pages: list[image], question -> answer")

    content = sig |> Chat.format(%{pages: [@img, @img2], question: "q"}, [], []) |> user_content()

    assert content == ["[[ ## pages ## ]]\n", @img, "\n", @img2, "\n[[ ## question ## ]]\nq"]
  end

  test "renders a labeled demo image inside the examples section before the live image" do
    sig = Dsxir.Signature.from_string!("photo: image, question -> answer")

    demo = %Dsxir.Demo{
      kind: :labeled,
      example: Dsxir.Example.new(%{photo: @img2, question: "dq", answer: "da"})
    }

    content = sig |> Chat.format(%{photo: @img, question: "q"}, [demo], []) |> user_content()

    assert content == [
             "Examples:\n\n[[ ## photo ## ]]\n",
             @img2,
             "\n[[ ## question ## ]]\ndq\n[[ ## answer ## ]]\nda\n\nNow your turn:\n\n[[ ## photo ## ]]\n",
             @img,
             "\n[[ ## question ## ]]\nq"
           ]
  end

  test "text_only_with_demos_is_binary" do
    sig = Dsxir.Signature.from_string!("question -> answer")
    demos = [%{question: "q1", answer: "a1"}, %{question: "q2", answer: "a2"}]

    content = sig |> Chat.format(%{question: "q"}, demos, []) |> user_content()

    assert content ==
             "Examples:\n\n[[ ## question ## ]]\nq1\n[[ ## answer ## ]]\na1\n\n" <>
               "[[ ## question ## ]]\nq2\n[[ ## answer ## ]]\na2\n\n" <>
               "Now your turn:\n\n[[ ## question ## ]]\nq"

    history = History.push(History.new(), :user, "Earlier?")

    content =
      HistorySig
      |> Chat.format(%{history: history, user_question: "Latest?"}, [], [])
      |> user_content()

    assert content == "[[ ## user_question ## ]]\nLatest?"
  end

  test "history messages precede the final user message carrying the image" do
    history =
      History.new()
      |> History.push(:user, "Earlier?")
      |> History.push(:assistant, "Earlier answer.")

    [_system, h1, h2, user] =
      Chat.format(HistoryPhotoSig, %{history: history, photo: @img}, [], [])

    assert %{role: :user, content: "Earlier?"} = h1
    assert %{role: :assistant, content: "Earlier answer."} = h2
    assert %{role: :user, content: ["[[ ## photo ## ]]\n", @img]} = user
  end

  test "an empty rendered demo adds no examples wrapper, two keep their separator" do
    sig = %Dsxir.Signature.Compiled{}

    assert sig |> Chat.format(%{}, [%{}], []) |> user_content() == ""

    assert sig |> Chat.format(%{}, [%{}, %{}], []) |> user_content() ==
             "Examples:\n\n\n\n\n\nNow your turn:\n\n"
  end
end
