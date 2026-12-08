defmodule Dsxir.LM.CacheTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.LM.Cache
  alias Dsxir.LM.StreamChunk

  @moduletag :tmp_dir

  @config [model: "m", api_key: "k"]
  @messages [%{role: "user", content: "hi"}]

  setup :set_mimic_from_context

  setup %{tmp_dir: dir} do
    cache_env(enabled: true, dir: dir)
  end

  defp cache_env(env) do
    stub(Application, :get_env, fn
      :dsxir, Cache, _default -> env
      app, key, default -> call_original(Application, :get_env, [app, key, default])
    end)

    :ok
  end

  defp entries(dir), do: Path.wildcard(Path.join([dir, "**", "*.bin"]))

  defp ok_fun(payload) do
    parent = self()

    fn ->
      send(parent, :impl_called)
      {:ok, payload, %Dsxir.Cost{input_tokens: 3}}
    end
  end

  defp fetch(fun, opts \\ [], config \\ @config),
    do: Cache.fetch(:text, Dsxir.LM.Sycophant, config, [@messages], opts, fun)

  describe "key/5" do
    test "ignores option order and non-request opts" do
      base = Cache.key(:text, M, [model: "m", api_key: "k"], [@messages], temperature: 1.0)

      assert base ==
               Cache.key(:text, M, [api_key: "k", model: "m"], [@messages], temperature: 1.0)

      assert base ==
               Cache.key(:text, M, [model: "m", api_key: "k"], [@messages],
                 temperature: 1.0,
                 stream: fn _ -> :ok end,
                 path: [:a],
                 metadata: %{req: 1}
               )

      assert base =~ ~r/\A[0-9a-f]{64}\z/
    end

    test "differs for credentials, model, nonce, kind and schema" do
      key = &Cache.key(&1, M, &2, &3, &4)
      base = key.(:text, @config, [@messages], [])

      variants = [
        key.(:text, Keyword.put(@config, :api_key, "other"), [@messages], []),
        key.(:text, Keyword.put(@config, :model, "other"), [@messages], []),
        key.(:text, @config, [@messages], _dsxir_nonce: {:bootstrap, 2}),
        key.(:object, @config, [@messages, :schema_a], []),
        key.(:embed, @config, [@messages], [])
      ]

      assert Enum.uniq([base | variants]) == [base | variants]

      refute key.(:object, @config, [@messages, :schema_a], []) ==
               key.(:object, @config, [@messages, :schema_b], [])
    end

    test "config and per-call opts are keyed separately" do
      refute Cache.key(:text, M, [model: "a"], [@messages], model: "c") ==
               Cache.key(:text, M, [model: "b"], [@messages], model: "c")
    end

    test "duplicate keys keep their precedence" do
      refute Cache.key(:text, M, [model: "a", model: "b"], [@messages], []) ==
               Cache.key(:text, M, [model: "b", model: "a"], [@messages], [])
    end
  end

  describe "enabled?/2" do
    test "false without app env" do
      cache_env([])
      refute Cache.enabled?(@config, [])
    end

    test "true when enabled and not bypassed" do
      assert Cache.enabled?(@config, [])
    end

    test "cache: false in opts bypasses" do
      refute Cache.enabled?(@config, cache: false)
    end

    test "cache: false in config bypasses" do
      refute Cache.enabled?(Keyword.put(@config, :cache, false), [])
    end

    test "cache: false in a settings frame bypasses" do
      Dsxir.Settings.context([cache: false], fn -> refute Cache.enabled?(@config, []) end)
    end
  end

  describe "fetch/6" do
    test "miss stores the payload, hit serves it at zero cost", %{tmp_dir: dir} do
      assert {:ok, "hello", %Dsxir.Cost{input_tokens: 3}} = fetch(ok_fun("hello"))
      assert_received :impl_called

      key = Cache.key(:text, Dsxir.LM.Sycophant, @config, [@messages], [])
      assert entries(dir) == [Path.join([dir, binary_part(key, 0, 2), key <> ".bin"])]

      assert {:ok, "hello", cost} = fetch(ok_fun("hello"))
      assert cost == Dsxir.Cost.zero()
      refute_received :impl_called
    end

    test "errors are not stored", %{tmp_dir: dir} do
      assert {:error, :boom} = fetch(fn -> {:error, :boom} end)
      assert entries(dir) == []
      assert {:ok, "x", _} = fetch(ok_fun("x"))
      assert_received :impl_called
    end

    test "bypassed or disabled calls always reach the impl and store nothing", %{tmp_dir: dir} do
      fetch(ok_fun("a"), cache: false)
      fetch(ok_fun("a"), cache: false)
      assert_received :impl_called
      assert_received :impl_called

      cache_env(enabled: false, dir: dir)
      fetch(ok_fun("a"))
      assert_received :impl_called
      assert entries(dir) == []
    end

    test "a corrupt entry is a miss and gets replaced", %{tmp_dir: dir} do
      fetch(ok_fun("hello"))
      [path] = entries(dir)
      File.write!(path, "garbage")

      assert {:ok, "hello", _} = fetch(ok_fun("hello"))
      assert_received :impl_called
      assert_received :impl_called
      assert :erlang.binary_to_term(File.read!(path)) == "hello"
    end

    @tag :capture_log
    test "write failure still returns the result", %{tmp_dir: dir} do
      blocker = Path.join(dir, "blocker")
      File.write!(blocker, "")
      cache_env(enabled: true, dir: blocker)

      assert {:ok, "hello", _} = fetch(ok_fun("hello"))
    end

    @tag :capture_log
    test "a write that fails after creating the temp file removes it", %{tmp_dir: dir} do
      stub(File, :write, fn tmp, _bin, modes ->
        call_original(File, :write, [tmp, "partial", modes])
        {:error, :enospc}
      end)

      assert {:ok, "hello", _} = fetch(ok_fun("hello"))
      assert Path.wildcard(Path.join([dir, "**", "*.tmp.*"])) == []
      assert entries(dir) == []
    end

    test "credentials are not stored in clear text", %{tmp_dir: dir} do
      fetch(ok_fun("hello"), [], model: "m", api_key: "sk-secret-123")
      [path] = entries(dir)
      refute File.read!(path) =~ "sk-secret-123"
    end

    test "concurrent identical misses leave one decodable entry", %{tmp_dir: dir} do
      results =
        1..10
        |> Task.async_stream(fn _ -> fetch(fn -> {:ok, "same", Dsxir.Cost.zero()} end) end)
        |> Enum.map(fn {:ok, r} -> r end)

      assert Enum.all?(results, &match?({:ok, "same", _}, &1))
      assert [path] = entries(dir)
      assert :erlang.binary_to_term(File.read!(path)) == "same"
      assert Path.wildcard(Path.join([dir, "**", "*.tmp.*"])) == []
    end

    test "a text hit replays to a 1-arity stream sink" do
      fetch(ok_fun("hello"))
      parent = self()
      fetch(ok_fun("hello"), stream: fn chunk -> send(parent, {:chunk, chunk}) end)

      zero = Dsxir.Cost.zero()
      assert_received {:chunk, %StreamChunk{type: :text_delta, data: "hello"}}
      assert_received {:chunk, %StreamChunk{type: :usage, data: ^zero}}
      assert_received {:chunk, %StreamChunk{type: :done, data: nil}}
    end

    test "a text hit replays to an accumulator stream sink" do
      fetch(ok_fun("hello"))
      parent = self()

      sink =
        {[],
         fn chunk, acc ->
           acc = [chunk.type | acc]
           if chunk.type == :done, do: send(parent, {:acc, Enum.reverse(acc)})
           acc
         end}

      fetch(ok_fun("hello"), stream: sink)
      assert_received {:acc, [:text_delta, :usage, :done]}
    end
  end

  describe "telemetry" do
    @describetag :capture_log

    setup do
      parent = self()
      id = "cache-test-#{System.unique_integer()}"

      :telemetry.attach(
        id,
        Dsxir.Telemetry.lm_cache(),
        fn _e, m, meta, _ -> send(parent, {:cache_event, m, meta}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(id) end)
    end

    test "emits miss then hit with kind, model and settings metadata" do
      Dsxir.Settings.context([metadata: %{req: 1}], fn ->
        fetch(ok_fun("hello"))
        fetch(ok_fun("hello"))
      end)

      assert_received {:cache_event, %{system_time: _},
                       %{kind: :text, outcome: :miss, model: "m", req: 1}}

      assert_received {:cache_event, _, %{outcome: :hit}}
    end

    test "emits nothing when bypassed" do
      fetch(ok_fun("hello"), cache: false)
      refute_received {:cache_event, _, _}
    end
  end

  describe "clear/0" do
    test "removes entries and empty shards, keeps other files", %{tmp_dir: dir} do
      fetch(ok_fun("a"))
      fetch(ok_fun("b"), temperature: 0.5)
      File.write!(Path.join(dir, "notes.txt"), "keep")
      [shard] = dir |> Path.join("??") |> Path.wildcard() |> Enum.take(1)
      hidden = Path.join(shard, ".keep.bin")
      File.write!(hidden, "keep")

      assert :ok = Cache.clear()
      assert File.exists?(hidden)
      assert Path.wildcard(Path.join([dir, "??", "*.bin"])) == []
      assert Enum.sort(File.ls!(dir)) == Enum.sort(["notes.txt", Path.basename(shard)])
    end

    test "returns :ok on a missing dir", %{tmp_dir: dir} do
      missing = Path.join(dir, "missing")
      cache_env(enabled: true, dir: missing)

      assert :ok = Cache.clear()
      refute File.exists?(missing)
    end

    test "treats glob characters in dir literally", %{tmp_dir: dir} do
      sibling = Path.join([dir, "cache1", "ab", "keep.bin"])
      File.mkdir_p!(Path.dirname(sibling))
      File.write!(sibling, "keep")
      cache_env(enabled: true, dir: Path.join(dir, "cache[1]"))

      fetch(ok_fun("a"))
      assert :ok = Cache.clear()
      assert File.exists?(sibling)
      assert File.ls!(Path.join(dir, "cache[1]")) == []
    end

    test "does not follow a symlinked shard", %{tmp_dir: dir} do
      outside = Path.join(dir, "outside")
      File.mkdir_p!(outside)
      external = Path.join(outside, String.duplicate("a", 64) <> ".bin")
      File.write!(external, "keep")
      cache_dir = Path.join(dir, "cache")
      File.mkdir_p!(cache_dir)
      File.ln_s!(outside, Path.join(cache_dir, "aa"))
      cache_env(enabled: true, dir: cache_dir)

      assert :ok = Cache.clear()
      assert File.exists?(external)
    end
  end
end
