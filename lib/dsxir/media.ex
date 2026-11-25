defmodule Dsxir.Media do
  @moduledoc false

  @media_types %{
    ".png" => "image/png",
    ".jpg" => "image/jpeg",
    ".jpeg" => "image/jpeg",
    ".gif" => "image/gif",
    ".webp" => "image/webp",
    ".pdf" => "application/pdf",
    ".csv" => "text/csv",
    ".txt" => "text/plain",
    ".md" => "text/markdown",
    ".html" => "text/html",
    ".json" => "application/json"
  }

  @doc false
  @spec media?(term()) :: boolean()
  def media?(%Dsxir.Image{}), do: true
  def media?(%Dsxir.File{}), do: true

  def media?([_ | _] = values), do: media_list?(values)
  def media?(_), do: false

  defp media_list?([]), do: true

  defp media_list?([value | rest]),
    do: (is_struct(value, Dsxir.Image) or is_struct(value, Dsxir.File)) and media_list?(rest)

  defp media_list?(_), do: false

  @doc false
  @spec media_field?(Dsxir.Signature.Field.t()) :: boolean()
  def media_field?(field), do: expected_type(field) != nil

  @doc false
  @spec expected_type(Dsxir.Signature.Field.t()) :: module() | {:list, module()} | nil
  def expected_type(%Dsxir.Signature.Field{zoi: %Zoi.Types.Struct{module: module}})
      when module in [Dsxir.Image, Dsxir.File],
      do: module

  def expected_type(%Dsxir.Signature.Field{
        zoi: %Zoi.Types.Array{inner: %Zoi.Types.Struct{module: module}}
      })
      when module in [Dsxir.Image, Dsxir.File],
      do: {:list, module}

  def expected_type(_), do: nil

  @doc false
  @spec valid?(Dsxir.Image.t() | Dsxir.File.t()) :: boolean()
  def valid?(%Dsxir.Image{data: data, url: url, media_type: type}) do
    (nonempty?(data) and is_nil(url) and nonempty?(type)) or (is_nil(data) and nonempty?(url))
  end

  def valid?(%Dsxir.File{data: data, url: nil, file_id: nil, media_type: type}),
    do: nonempty?(data) and nonempty?(type)

  def valid?(%Dsxir.File{data: nil, url: url, file_id: nil}), do: nonempty?(url)
  def valid?(%Dsxir.File{data: nil, url: nil, file_id: id}), do: nonempty?(id)
  def valid?(%Dsxir.File{}), do: false

  defp nonempty?(value), do: is_binary(value) and byte_size(value) > 0

  @doc false
  @spec placeholder(Dsxir.Image.t() | Dsxir.File.t()) :: String.t()
  def placeholder(%Dsxir.Image{media_type: type, url: url}),
    do: "<image #{type || redact(url)}>"

  def placeholder(%Dsxir.File{media_type: type, filename: filename, url: url, file_id: id}) do
    "<" <>
      Enum.join(Enum.reject(["file", type || redact(url) || id, filename], &is_nil/1), " ") <>
      ">"
  end

  defp redact(<<scheme::binary-size(5), _::binary>> = url) when is_binary(url) do
    if String.downcase(scheme) == "data:" do
      case :binary.split(url, ",") do
        [prefix, _] -> prefix <> ",..."
        [_] -> "data:..."
      end
    else
      url
    end
  end

  defp redact(value), do: value

  @doc false
  def inspect_media(label, data, parts) do
    size =
      if is_binary(data), do: :erlang.float_to_binary(byte_size(data) / 1024, decimals: 1) <> "KB"

    "#Dsxir.#{label}<" <>
      Enum.join(Enum.filter(Enum.map(parts, &redact/1) ++ [size], &is_binary/1), " ") <> ">"
  end

  @doc false
  def encode(value, tag, opts) do
    map =
      value
      |> Map.from_struct()
      |> Map.update!(:data, fn
        nil -> nil
        bytes -> Base.encode64(bytes)
      end)
      |> Map.reject(fn {_, v} -> is_nil(v) end)
      |> Map.put(:__dsxir_media__, tag)

    Jason.Encode.map(map, opts)
  end

  @doc false
  @spec decode(term()) :: term()
  def decode(%{"__dsxir_media__" => "image"} = map) do
    %Dsxir.Image{data: decode_data(map), url: map["url"], media_type: map["media_type"]}
  end

  def decode(%{"__dsxir_media__" => "file"} = map) do
    %Dsxir.File{
      data: decode_data(map),
      url: map["url"],
      file_id: map["file_id"],
      media_type: map["media_type"],
      filename: map["filename"]
    }
  end

  def decode(values) when is_list(values), do: Enum.map(values, &decode/1)
  def decode(value), do: value

  defp decode_data(%{"data" => data}) when is_binary(data) do
    case Base.decode64(data) do
      {:ok, decoded} -> decoded
      :error -> raise_invalid_data()
    end
  end

  defp decode_data(%{"data" => _}), do: raise_invalid_data()
  defp decode_data(_), do: nil

  defp raise_invalid_data,
    do: raise(Dsxir.Errors.Invalid.Configuration, key: :media, reason: :invalid_media_data)

  @doc false
  @spec media_type_for(Path.t()) :: {:ok, String.t()} | :error
  def media_type_for(path),
    do: Map.fetch(@media_types, path |> Path.extname() |> String.downcase())

  @doc false
  def read_path(path, opts) do
    with {:ok, data} <- File.read(path),
         true <- data != <<>> || {:error, :einval},
         {:ok, type} <- path_type(path, opts) do
      {:ok, data, type}
    end
  end

  defp path_type(path, opts) do
    case Keyword.fetch(opts, :media_type) do
      {:ok, type} ->
        {:ok, type}

      :error ->
        case media_type_for(path) do
          {:ok, type} -> {:ok, type}
          :error -> {:error, :unknown_media_type}
        end
    end
  end

  @doc false
  def raise_path_error(path, :unknown_media_type),
    do: raise(ArgumentError, "unknown media type for #{path}")

  def raise_path_error(path, reason),
    do: raise(File.Error, reason: reason, action: "read file", path: path)
end
