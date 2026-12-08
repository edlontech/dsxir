defmodule Dsxir.Integration.LMCacheLiveTest do
  @moduledoc """
  Live-LM acceptance for `Dsxir.LM.Cache`. Tagged `:integration` and excluded
  from the default `mix test` run. Opt in with `mix test.integration` or
  `mix test --include integration test/dsxir/integration/lm_cache_live_test.exs`.

  Requires `OPENAI_API_KEY`; skipped when missing. For each shipped impl
  (`Dsxir.LM.Sycophant`, `Dsxir.LM.ReqLLM`) the same real request runs twice:
  the first reaches the provider and is stored, the second must be a cache hit
  (telemetry `outcome: :hit`, zero cost) with the same result. This proves real
  provider payloads survive the disk round trip and that streaming replay feeds
  the real stream parser.
  """

  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Prediction
  alias Dsxir.Predictor.Predict
  alias Dsxir.Stream.Event
  alias Dsxir.Test.Fixtures.AnswerProgram
  alias Dsxir.Test.Fixtures.AnswerQuestion

  @moduletag :integration
  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  @model "openai:gpt-6-luna"
  @embedding_model "openai:text-embedding-3-small"
  @question %{question: "What is the capital of France?"}

  setup_all do
    case System.get_env("OPENAI_API_KEY") do
      key when is_binary(key) and key != "" -> {:ok, api_key: key}
      _ -> {:skip, "OPENAI_API_KEY not set"}
    end
  end

  setup :set_mimic_from_context

  setup %{tmp_dir: dir} do
    stub(Application, :get_env, fn
      :dsxir, Dsxir.LM.Cache, _default -> [enabled: true, dir: dir]
      # Sycophant streaming needs an explicit Tesla adapter; dsxir does not configure one.
      :sycophant, :tesla, _default -> [adapter: Tesla.Adapter.Mint]
      app, key, default -> call_original(Application, :get_env, [app, key, default])
    end)

    handler = "lm-cache-live-#{System.unique_integer()}"

    :telemetry.attach(
      handler,
      Dsxir.Telemetry.lm_cache(),
      &Dsxir.Test.TelemetryHandler.forward/4,
      %{parent: self(), tag: :cache}
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    :ok
  end

  defp entries(dir), do: Path.wildcard(Path.join([dir, "??", "*.bin"]))

  defp assert_outcomes(expected) do
    outcomes =
      for _ <- expected do
        assert_receive {:cache, _, _, %{outcome: outcome}}, 1_000
        outcome
      end

    refute_received {:cache, _, _, _}
    assert outcomes == expected
  end

  defp forward(lm, adapter) do
    Dsxir.context([lm: lm, adapter: adapter], fn ->
      {_state, prediction} =
        Predict.forward(%Dsxir.Program.State{}, AnswerQuestion, @question, [])

      prediction
    end)
  end

  defp stream(lm) do
    Dsxir.context([lm: lm, adapter: Dsxir.Adapter.Chat], fn ->
      AnswerProgram
      |> Dsxir.Program.new()
      |> Dsxir.stream(:answer, @question, listen: [:answer])
      |> Enum.to_list()
    end)
  end

  for impl <- [Dsxir.LM.Sycophant, Dsxir.LM.ReqLLM] do
    describe inspect(impl) do
      @describetag impl: impl

      test "Chat adapter: a repeat Predict is served from disk", %{
        impl: impl,
        api_key: key,
        tmp_dir: dir
      } do
        lm = {impl, [model: @model, api_key: key]}

        first = forward(lm, Dsxir.Adapter.Chat)
        second = forward(lm, Dsxir.Adapter.Chat)

        assert_outcomes([:miss, :hit])
        assert first.lm_usage.input_tokens > 0
        assert second.lm_usage == Dsxir.Cost.zero()
        assert second.fields == first.fields
        assert first[:answer] =~ ~r/paris/i
        assert length(entries(dir)) == 1
      end

      test "Json adapter: a repeat structured call is served from disk", %{
        impl: impl,
        api_key: key
      } do
        lm = {impl, [model: @model, api_key: key]}

        first = forward(lm, Dsxir.Adapter.Json)
        second = forward(lm, Dsxir.Adapter.Json)

        assert_outcomes([:miss, :hit])
        assert second.lm_usage == Dsxir.Cost.zero()
        assert second.fields == first.fields
        assert first[:answer] =~ ~r/paris/i
      end

      test "streaming: a repeat stream replays through the real parser", %{
        impl: impl,
        api_key: key
      } do
        lm = {impl, [model: @model, api_key: key]}

        live = stream(lm)
        replayed = stream(lm)

        assert_outcomes([:miss, :hit])
        assert %Prediction{} = live_pred = List.last(live)
        assert %Prediction{} = replayed_pred = List.last(replayed)
        assert replayed_pred.fields == live_pred.fields

        deltas = for %Event{type: :field_delta, field: :answer, data: d} <- replayed, do: d
        assert String.trim(Enum.join(deltas)) == String.trim(replayed_pred[:answer])
      end

      test "embed: a repeat embedding is served from disk", %{impl: impl, api_key: key} do
        lm = {impl, [model: @embedding_model, api_key: key]}

        [first, second] =
          Dsxir.context([lm: lm], fn ->
            for _ <- 1..2, do: Dsxir.LM.embed(["the capital of France"], [])
          end)

        assert_outcomes([:miss, :hit])
        assert {:ok, [vector], _cost} = first
        assert is_float(hd(vector))
        assert {:ok, [^vector], cost} = second
        assert cost == Dsxir.Cost.zero()
      end
    end
  end
end
