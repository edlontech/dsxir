defmodule Dsxir.LM.Cache do
  @moduledoc """
  Opt-in, persistent, request-level cache for `Dsxir.LM` calls.

  The `Dsxir.LM` dispatchers route every impl call through `fetch/6`. When the
  cache is enabled, an identical request (same kind, impl, config, credentials,
  messages and request options) is served from a file on disk at zero cost.

  Enable it in application config:

      config :dsxir, Dsxir.LM.Cache, enabled: true

  Keys (read at call time):

    * `:enabled` (default `false`) — master switch.
    * `:dir` (default `:filename.basedir(:user_cache, "dsxir")/lm`) — where
      entries live, one file per entry under a two-character shard directory.

  `cache: false` per call, in the LM config tuple, or in a `Dsxir.context/2`
  frame bypasses the cache (no read, no write). Only the response payload is
  written to disk; the request, including credentials, exists on disk only as
  the SHA-256 key in the file name. Errors are never stored.

  Every enabled, non-bypassed call emits `[:dsxir, :lm, :cache]` (see
  `Dsxir.Telemetry`).
  """

  require Logger

  alias Dsxir.LM.StreamChunk

  @type kind :: :text | :object | :embed
  @type result :: {:ok, term(), Dsxir.Cost.t()} | {:error, term()}

  @key_version 1
  @non_key_opts [
    :stream,
    :listen,
    :cache,
    :path,
    :adapter,
    :_cost_scope,
    :degraded,
    :hint,
    :lm,
    :callbacks,
    :call_plugs,
    :program_plugs,
    :metadata,
    :hints
  ]

  @doc """
  Serve from cache or call `fun`, storing a successful payload.

  `parts` is `[messages]` for `:text`, `[messages, schema]` for `:object` and
  `[inputs]` for `:embed`. A hit returns `{:ok, payload, Dsxir.Cost.zero()}`
  and, for `:text` with a `:stream` sink in `opts`, replays the payload as one
  `:text_delta`, a zero `:usage` and `:done`.
  """
  @spec fetch(kind(), module(), keyword(), [term()], keyword(), (-> result())) :: result()
  def fetch(kind, impl, config, parts, opts, fun) do
    if enabled?(config, opts) do
      path = path(key(kind, impl, config, parts, opts))
      serve(read(path), path, kind, config, opts, fun)
    else
      fun.()
    end
  end

  defp serve({:ok, payload}, _path, kind, config, opts, _fun) do
    emit(kind, :hit, config, opts)
    if kind == :text, do: replay_stream(Keyword.get(opts, :stream), payload)
    {:ok, payload, Dsxir.Cost.zero()}
  end

  defp serve(:miss, path, kind, config, opts, fun) do
    emit(kind, :miss, config, opts)

    with {:ok, payload, _usage} = ok <- fun.() do
      write(path, payload)
      ok
    end
  end

  @doc "True when app env enables the cache and no level sets `cache: false`."
  @spec enabled?(keyword(), keyword()) :: boolean()
  def enabled?(config, opts) do
    Keyword.get(env(), :enabled, false) == true and
      Keyword.get(opts, :cache) != false and
      Keyword.get(config, :cache) != false and
      Dsxir.Settings.resolve(:cache, true) != false
  end

  @doc "Hex SHA-256 cache key for a request."
  @spec key(kind(), module(), keyword(), [term()], keyword()) :: String.t()
  def key(kind, impl, config, parts, opts) do
    # Config and opts are hashed separately: impls differ in which one wins
    # (e.g. `Dsxir.LM.ReqLLM` always uses the config `:model`).
    {@key_version, kind, impl, normalize(config), normalize(opts), parts}
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  # Sort by key only: the stable sort keeps duplicate keys in precedence order.
  defp normalize(keyword),
    do: keyword |> Keyword.drop(@non_key_opts) |> Enum.sort_by(&elem(&1, 0))

  @doc "Remove all cache entries from the configured directory."
  @spec clear() :: :ok
  def clear do
    dir = dir()

    # Only names this module writes, and only real directories (never follow a symlinked shard).
    for shard <- ls(dir),
        shard =~ ~r/\A[0-9a-f]{2}\z/,
        shard_dir = Path.join(dir, shard),
        match?({:ok, %File.Stat{type: :directory}}, File.lstat(shard_dir)) do
      for file <- ls(shard_dir), file =~ ~r/\A[0-9a-f]{64}\.bin\z/ do
        File.rm(Path.join(shard_dir, file))
      end

      # rmdir only removes empty directories, so shards holding other files stay.
      File.rmdir(shard_dir)
    end

    :ok
  end

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> names
      {:error, _} -> []
    end
  end

  defp env, do: Application.get_env(:dsxir, __MODULE__, [])

  defp dir do
    Keyword.get_lazy(env(), :dir, fn ->
      Path.join(:filename.basedir(:user_cache, "dsxir"), "lm")
    end)
  end

  defp path(key), do: Path.join([dir(), binary_part(key, 0, 2), key <> ".bin"])

  defp read(path) do
    case File.read(path) do
      {:ok, bin} -> {:ok, :erlang.binary_to_term(bin, [:safe])}
      {:error, _} -> :miss
    end
  rescue
    ArgumentError ->
      _ = File.rm(path)
      :miss
  end

  defp write(path, payload) do
    # Random suffix: several BEAM instances may share one cache dir.
    tmp = path <> ".tmp." <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)

    result =
      case File.mkdir_p(Path.dirname(path)) do
        :ok -> write_new(tmp, path, :erlang.term_to_binary(payload))
        error -> error
      end

    with {:error, reason} <- result do
      Logger.debug("Dsxir.LM.Cache could not write #{path}: #{inspect(reason)}")
    end
  end

  defp write_new(tmp, path, bin) do
    case File.write(tmp, bin, [:exclusive]) do
      # Another writer owns tmp: leave it alone.
      {:error, :eexist} = error ->
        error

      written ->
        with :ok <- written, :ok <- File.rename(tmp, path) do
          :ok
        else
          error ->
            _ = File.rm(tmp)
            error
        end
    end
  end

  defp replay_stream(nil, _text), do: :ok

  defp replay_stream(sink, text) do
    chunks = [
      %StreamChunk{type: :text_delta, data: text},
      %StreamChunk{type: :usage, data: Dsxir.Cost.zero()},
      %StreamChunk{type: :done, data: nil}
    ]

    case sink do
      fun when is_function(fun, 1) -> Enum.each(chunks, fun)
      {acc, fun} when is_function(fun, 2) -> Enum.reduce(chunks, acc, fun)
    end
  end

  defp emit(kind, outcome, config, opts) do
    merged = Keyword.merge(config, opts)
    model = (kind == :embed && merged[:embedding_model]) || merged[:model]

    Dsxir.Telemetry.emit(
      Dsxir.Telemetry.lm_cache(),
      %{system_time: System.system_time()},
      Map.merge(Dsxir.Settings.resolve(:metadata, %{}), %{
        kind: kind,
        outcome: outcome,
        model: model
      })
    )
  end
end
