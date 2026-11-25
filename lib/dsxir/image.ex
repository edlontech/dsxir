defmodule Dsxir.Image do
  @moduledoc "An image supplied as raw bytes or a URL."

  defstruct [:data, :url, :media_type]

  @type t :: %__MODULE__{
          data: binary() | nil,
          url: String.t() | nil,
          media_type: String.t() | nil
        }

  @doc "Build an image from a URL without fetching it."
  @spec new(String.t(), keyword()) :: t()
  def new(url, opts \\ []) when is_binary(url) and byte_size(url) > 0 do
    %__MODULE__{url: url, media_type: opts[:media_type]}
  end

  @doc "Read an image from a local path."
  @spec from_path(Path.t(), keyword()) ::
          {:ok, t()} | {:error, File.posix() | :unknown_media_type}
  def from_path(path, opts \\ []) do
    with {:ok, data, type} <- Dsxir.Media.read_path(path, opts) do
      {:ok, from_binary(data, type)}
    end
  end

  @doc "Read an image from a local path, raising on failure."
  @spec from_path!(Path.t(), keyword()) :: t()
  def from_path!(path, opts \\ []) do
    case from_path(path, opts) do
      {:ok, image} -> image
      {:error, reason} -> Dsxir.Media.raise_path_error(path, reason)
    end
  end

  @doc "Build an inline image from non-empty raw bytes."
  @spec from_binary(binary(), String.t()) :: t()
  def from_binary(data, media_type)
      when is_binary(data) and byte_size(data) > 0 and is_binary(media_type) and
             byte_size(media_type) > 0 do
    %__MODULE__{data: data, media_type: media_type}
  end

  def from_binary(_, _),
    do: raise(ArgumentError, "image data must be non-empty bytes with a media type")

  defimpl Inspect do
    def inspect(image, _opts),
      do: Dsxir.Media.inspect_media("Image", image.data, [image.media_type, image.url])
  end

  defimpl Jason.Encoder do
    def encode(value, opts), do: Dsxir.Media.encode(value, "image", opts)
  end
end
