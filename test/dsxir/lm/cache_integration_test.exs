defmodule Dsxir.LM.CacheIntegrationTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.LM.StreamChunk
  alias Dsxir.Predictor.Predict
  alias Dsxir.Test.Fixtures.AnswerQuestion

  @moduletag :tmp_dir

  @lm {Dsxir.LM.Sycophant, [model: "stub", api_key: "k1"]}
  @messages [%{role: "user", content: "hi"}]

  setup :set_mimic_from_context

  setup %{tmp_dir: dir} do
    cache_env(enabled: true, dir: dir)
  end

  defp cache_env(env) do
    stub(Application, :get_env, fn
      :dsxir, Dsxir.LM.Cache, _default -> env
      app, key, default -> call_original(Application, :get_env, [app, key, default])
    end)

    :ok
  end

  defp entries(dir), do: Path.wildcard(Path.join([dir, "**", "*.bin"]))

  defp counting_text(reply) do
    parent = self()

    stub(Dsxir.LM.Sycophant, :generate_text, fn _config, _msgs, _opts ->
      send(parent, :impl_called)
      {:ok, reply, %Dsxir.Cost{input_tokens: 7, calls: 1}}
    end)
  end

  defp impl_calls(count \\ 0) do
    receive do
      :impl_called -> impl_calls(count + 1)
    after
      0 -> count
    end
  end

  defp forward(opts \\ [], lm \\ @lm) do
    Dsxir.context([lm: lm], fn ->
      Predict.forward(%Dsxir.Program.State{}, AnswerQuestion, %{question: "?"}, opts)
    end)
  end

  describe "dispatchers" do
    test "generate_text/2 serves a repeat from the cache" do
      counting_text("hello")

      results =
        Dsxir.context([lm: @lm], fn ->
          for _ <- 1..2, do: Dsxir.LM.generate_text(@messages, temperature: 0.0)
        end)

      zero = Dsxir.Cost.zero()
      assert [{:ok, "hello", %Dsxir.Cost{input_tokens: 7}}, {:ok, "hello", ^zero}] = results
      assert impl_calls() == 1
    end

    test "generate_object/3 serves a repeat from the cache" do
      schema = Zoi.object(%{answer: Zoi.string()})
      zero = Dsxir.Cost.zero()

      expect(Dsxir.LM.Sycophant, :generate_object, fn _config, _msgs, _schema, _opts ->
        {:ok, %{answer: "x"}, %Dsxir.Cost{input_tokens: 4, calls: 1}}
      end)

      Dsxir.context([lm: @lm], fn ->
        assert {:ok, %{answer: "x"}, %Dsxir.Cost{input_tokens: 4}} =
                 Dsxir.LM.generate_object(@messages, schema, [])

        assert {:ok, %{answer: "x"}, ^zero} = Dsxir.LM.generate_object(@messages, schema, [])
      end)
    end

    test "embed/2 serves a repeat from the cache and still emits a zero-cost embed stop" do
      parent = self()
      handler = "embed-stop-#{System.unique_integer()}"

      :telemetry.attach(
        handler,
        Dsxir.Telemetry.lm_embed_stop(),
        &Dsxir.Test.TelemetryHandler.forward/4,
        %{parent: parent, tag: :embed_stop}
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      expect(Dsxir.LM.Sycophant, :embed, fn _config, _inputs, _opts ->
        {:ok, [[0.1]], %Dsxir.Cost{input_tokens: 5, calls: 1}}
      end)

      zero = Dsxir.Cost.zero()

      Dsxir.context([lm: @lm], fn ->
        assert {:ok, [[0.1]], %Dsxir.Cost{input_tokens: 5}} = Dsxir.LM.embed(["a"], [])
        assert {:ok, [[0.1]], ^zero} = Dsxir.LM.embed(["a"], [])
      end)

      assert_receive {:embed_stop, _, _, %{cost: %Dsxir.Cost{input_tokens: 5}}}
      assert_receive {:embed_stop, _, _, %{cost: ^zero}}
    end

    test "errors are not cached by any dispatcher", %{tmp_dir: dir} do
      schema = Zoi.object(%{answer: Zoi.string()})
      expect(Dsxir.LM.Sycophant, :generate_text, 2, fn _, _, _ -> {:error, :text_boom} end)
      expect(Dsxir.LM.Sycophant, :generate_object, 2, fn _, _, _, _ -> {:error, :obj_boom} end)
      expect(Dsxir.LM.Sycophant, :embed, 2, fn _, _, _ -> {:error, :embed_boom} end)

      Dsxir.context([lm: @lm], fn ->
        for _ <- 1..2 do
          assert {:error, :text_boom} = Dsxir.LM.generate_text(@messages, [])
          assert {:error, :obj_boom} = Dsxir.LM.generate_object(@messages, schema, [])
          assert {:error, :embed_boom} = Dsxir.LM.embed(["a"], [])
        end
      end)

      assert entries(dir) == []
    end

    test "a streaming miss streams live, a repeat replays to both sink forms" do
      parent = self()

      expect(Dsxir.LM.Sycophant, :generate_text, fn _config, _msgs, opts ->
        sink = Keyword.fetch!(opts, :stream)
        sink.(%StreamChunk{type: :text_delta, data: "hel"})
        sink.(%StreamChunk{type: :text_delta, data: "lo"})
        {:ok, "hello", Dsxir.Cost.zero()}
      end)

      Dsxir.context([lm: @lm], fn ->
        Dsxir.LM.generate_text(@messages, stream: &send(parent, {:live, &1.data}))
        Dsxir.LM.generate_text(@messages, stream: &send(parent, {:replay, &1.type}))

        acc_sink = {[], fn chunk, acc -> [chunk.type | acc] |> tap(&send(parent, {:acc, &1})) end}
        Dsxir.LM.generate_text(@messages, stream: acc_sink)
      end)

      assert_received {:live, "hel"}
      assert_received {:live, "lo"}
      assert_received {:replay, :text_delta}
      assert_received {:replay, :usage}
      assert_received {:replay, :done}
      assert_received {:acc, [:done, :usage, :text_delta]}
    end
  end

  describe "Predict end to end" do
    test "a repeat forward makes no impl call, returns an equal prediction at zero cost" do
      counting_text("[[ ## answer ## ]]\n42")

      {_, first} = forward()
      {{_, second}, cost} = Dsxir.Cost.track(fn -> forward() end)

      assert first.fields == second.fields
      assert first.completions == second.completions
      assert second.lm_usage == Dsxir.Cost.zero()
      assert second[:answer] == "42"
      assert impl_calls() == 1
      assert cost == Dsxir.Cost.zero()
    end

    test "cache: false at each level bypasses the cache", %{tmp_dir: dir} do
      counting_text("[[ ## answer ## ]]\n42")

      forward(cache: false)
      forward(cache: false)

      lm_off = {Dsxir.LM.Sycophant, [model: "stub", api_key: "k1", cache: false]}
      forward([], lm_off)
      forward([], lm_off)

      Dsxir.context([cache: false], fn ->
        forward()
        forward()
      end)

      assert impl_calls() == 6
      assert entries(dir) == []
    end

    test "requests differing only in api_key do not share an entry" do
      counting_text("[[ ## answer ## ]]\n42")

      forward()
      forward([], {Dsxir.LM.Sycophant, [model: "stub", api_key: "k2"]})

      assert impl_calls() == 2
    end

    test "nothing is cached without app config", %{tmp_dir: dir} do
      cache_env([])
      counting_text("[[ ## answer ## ]]\n42")

      forward()
      forward()

      assert impl_calls() == 2
      assert entries(dir) == []
    end

    test "each cached call emits one [:dsxir, :lm, :cache] event" do
      counting_text("[[ ## answer ## ]]\n42")
      handler = "lm-cache-#{System.unique_integer()}"

      :telemetry.attach(
        handler,
        Dsxir.Telemetry.lm_cache(),
        &Dsxir.Test.TelemetryHandler.forward/4,
        %{parent: self(), tag: :cache}
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      forward()
      assert_received {:cache, _, _, %{outcome: :miss, kind: :text}}
      refute_received {:cache, _, _, _}

      forward()
      assert_received {:cache, _, _, %{outcome: :hit, kind: :text}}
      refute_received {:cache, _, _, _}
    end
  end
end
