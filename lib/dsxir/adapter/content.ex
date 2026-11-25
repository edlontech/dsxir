defmodule Dsxir.Adapter.Content do
  @moduledoc false

  @type segment :: Dsxir.Adapter.segment()

  @doc false
  @spec join([segment() | list()]) :: String.t() | [segment()]
  def join(segments) do
    merged =
      segments
      |> List.flatten()
      |> Enum.chunk_by(&is_binary/1)
      |> Enum.flat_map(fn
        [text | _] = texts when is_binary(text) -> [IO.iodata_to_binary(texts)]
        media -> media
      end)

    case merged do
      [] -> ""
      [text] when is_binary(text) -> text
      parts -> parts
    end
  end

  @doc false
  @spec user_content([[segment() | list()]], [segment() | list()]) :: String.t() | [segment()]
  def user_content(rendered_demos, input_segments) do
    case rendered_demos |> Enum.intersperse("\n\n") |> join() do
      "" -> join(input_segments)
      demos -> join(["Examples:\n\n", demos, "\n\nNow your turn:\n\n", input_segments])
    end
  end

  @doc false
  @spec render_value(term()) :: [segment()]
  def render_value(%module{} = media) when module in [Dsxir.Image, Dsxir.File] do
    if Dsxir.Media.valid?(media),
      do: [media],
      else: raise(%Dsxir.Errors.Invalid.Input{field: nil, expected: :valid_media, value: media})
  end

  def render_value([_ | _] = values) do
    if Dsxir.Media.media?(values),
      do: values |> Enum.map(&render_value/1) |> Enum.intersperse(["\n"]) |> Enum.concat(),
      else: [Jason.encode!(values)]
  end

  def render_value(value) when is_binary(value), do: [value]
  def render_value(value), do: [Jason.encode!(value)]
end
