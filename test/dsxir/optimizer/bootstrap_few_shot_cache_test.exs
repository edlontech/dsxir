defmodule Dsxir.Optimizer.BootstrapFewShotCacheTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Optimizer.BootstrapFewShot
  alias Dsxir.Program
  alias Dsxir.Test.Fixtures.QA

  @moduletag :tmp_dir

  setup :set_mimic_from_context

  setup %{tmp_dir: dir} do
    stub(Application, :get_env, fn
      :dsxir, Dsxir.LM.Cache, _default -> [enabled: true, dir: dir]
      app, key, default -> call_original(Application, :get_env, [app, key, default])
    end)

    :ok
  end

  test "rerunning the same compile with max_rounds: 2 makes no LM impl calls" do
    counter = :counters.new(1, [:atomics])

    stub(Dsxir.LM.Sycophant, :generate_text, fn _config, _messages, _opts ->
      :counters.add(counter, 1, 1)
      {:ok, "[[ ## a ## ]]\nbad-x", Dsxir.LM.empty_usage()}
    end)

    compile = fn ->
      Dsxir.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fn ->
        BootstrapFewShot.compile(
          Program.new(QA.Prog),
          QA.trainset_10() |> Enum.take(3),
          fn _e, _p, _t -> 0.0 end,
          max_labeled_demos: 0,
          max_rounds: 2,
          max_errors: 0,
          deterministic: true
        )
      end)
    end

    assert {:ok, _, _} = compile.()
    assert :counters.get(counter, 1) == 6

    assert {:ok, _, _} = compile.()
    assert :counters.get(counter, 1) == 6
  end
end
