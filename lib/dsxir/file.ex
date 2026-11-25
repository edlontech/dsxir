defmodule Dsxir.File do
  @moduledoc "A file supplied as raw bytes, a URL, or a provider file ID."

  defstruct [:data, :url, :file_id, :media_type, :filename]

  @type t :: %__MODULE__{
          data: binary() | nil,
          url: String.t() | nil,
          file_id: String.t() | nil,
          media_type: String.t() | nil,
          filename: String.t() | nil
        }

  @doc "Build a file from exactly one URL or provider file ID."
  @spec new(keyword()) :: t()
  def new(opts) do
    file = %__MODULE__{
      url: opts[:url],
      file_id: opts[:file_id],
      media_type: opts[:media_type],
      filename: opts[:filename]
    }

    if Dsxir.Media.valid?(file),
      do: file,
      else: raise(ArgumentError, "exactly one URL or file ID is required")
  end

  @doc "Build an inline file from non-empty raw bytes."
  @spec from_binary(binary(), String.t(), keyword()) :: t()
  def from_binary(data, media_type, opts \\ [])

  def from_binary(data, media_type, opts)
      when is_binary(data) and byte_size(data) > 0 and is_binary(media_type) and
             byte_size(media_type) > 0 do
    %__MODULE__{data: data, media_type: media_type, filename: opts[:filename]}
  end

  def from_binary(_, _, _),
    do: raise(ArgumentError, "file data must be non-empty bytes with a media type")

  @doc "Read a file from a local path."
  @spec from_path(Path.t(), keyword()) ::
          {:ok, t()} | {:error, Elixir.File.posix() | :unknown_media_type}
  def from_path(path, opts \\ []) do
    with {:ok, data, type} <- Dsxir.Media.read_path(path, opts) do
      {:ok, from_binary(data, type, filename: Path.basename(path))}
    end
  end

  defimpl Inspect do
    def inspect(file, _opts),
      do:
        Dsxir.Media.inspect_media("File", file.data, [
          file.media_type,
          file.filename,
          file.url,
          file.file_id
        ])
  end

  defimpl Jason.Encoder do
    def encode(value, opts), do: Dsxir.Media.encode(value, "file", opts)
  end

  @doc "Read a file from a local path, raising on failure."
  @spec from_path!(Path.t(), keyword()) :: t()
  def from_path!(path, opts \\ []) do
    case from_path(path, opts) do
      {:ok, file} -> file
      {:error, reason} -> Dsxir.Media.raise_path_error(path, reason)
    end
  end
end
