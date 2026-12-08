defmodule Dsxir.Optimizer.BootstrapBundleShuffleTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Optimizer.BootstrapFewShot
  alias Dsxir.Optimizer.GEPA
  alias Dsxir.Optimizer.MIPROv2
  alias Dsxir.Program
  alias Dsxir.Test.Fixtures.QA

  setup :set_mimic_global

  setup do
    Mimic.copy(BootstrapFewShot)
    parent = self()

    stub(BootstrapFewShot, :compile, fn _student, trainset, _metric, _opts ->
      send(parent, {:bundle, Enum.map(trainset, & &1.data.q)})
      {:error, :stubbed}
    end)

    :ok
  end

  defp trainset,
    do: for(i <- 1..12, do: Dsxir.Example.new(%{q: "q-#{i}", a: "a-#{i}"}, input_keys: [:q]))

  defp metric, do: fn _e, _p, _t -> 1.0 end

  defp bundle_orders do
    receive do
      {:bundle, order} -> [order | bundle_orders()]
    after
      0 -> []
    end
  end

  defp assert_distinct_and_repeatable(run) do
    run.()
    first = bundle_orders()
    run.()
    second = bundle_orders()

    assert [a, b | _] = first
    refute hd(a) == hd(b)
    assert first == second
  end

  test "MIPROv2 bootstrap bundles walk the trainset in different, seed-stable orders" do
    lm = {Dsxir.Test.Fixtures.StubProposerLM, [model: "stub", reply: "1. instr"]}

    assert_distinct_and_repeatable(fn ->
      Dsxir.context([lm: lm], fn ->
        {:ok, _, _} =
          MIPROv2.init_session(Program.new(QA.Prog), trainset(), metric(),
            sampler: Dsxir.Optimizer.Search.Random,
            num_trials: 2,
            num_instruction_candidates: 2,
            num_demo_sets: 4,
            minibatch_size: 2,
            seed: 42
          )
      end)
    end)
  end

  test "GEPA bootstrap bundles walk the trainset in different, seed-stable orders" do
    Mimic.copy(Program)
    stub(Program, :forward, fn prog, _ -> {prog, %Dsxir.Prediction{fields: %{a: "x"}}} end)

    assert_distinct_and_repeatable(fn ->
      {:ok, _, _} =
        GEPA.init_session(Program.new(QA.Prog), trainset(), metric(),
          reflective_lm: {Dsxir.LM.Sycophant, [model: "stub"]},
          num_demo_bundles: 4,
          seed: 7
        )
    end)
  end
end
