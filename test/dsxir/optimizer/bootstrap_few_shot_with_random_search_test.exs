defmodule Dsxir.Optimizer.BootstrapFewShotWithRandomSearchTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Optimizer
  alias Dsxir.Optimizer.BootstrapFewShotWithRandomSearch, as: BootstrapRS
  alias Dsxir.Optimizer.BootstrapFewShotWithRandomSearch.Sampler
  alias Dsxir.OptimizerSession
  alias Dsxir.Program
  alias Dsxir.Test.Fixtures.QA

  setup :set_mimic_global

  setup do
    Mimic.copy(Dsxir.LM.Sycophant)

    on_exit(fn ->
      case :ets.whereis(:dsxir_optimizer_sessions) do
        :undefined -> :ok
        _ -> :ets.delete_all_objects(:dsxir_optimizer_sessions)
      end
    end)

    :ok
  end

  # Answers well only when the user prompt carries a rendered demo (its output
  # field), so zero-shot scores 0 and demo-bearing candidates score 100.
  defp demo_sensitive_lm do
    Mimic.stub(Dsxir.LM.Sycophant, :generate_text, fn _config, messages, _opts ->
      user = Enum.find(messages, &(&1.role == :user))
      answer = if inspect(user.content) =~ "[[ ## a ## ]]", do: "good-x", else: "bad-x"
      {:ok, "[[ ## a ## ]]\n#{answer}", Dsxir.LM.empty_usage()}
    end)
  end

  defp stub_lm(reply) do
    Mimic.stub(Dsxir.LM.Sycophant, :generate_text, fn _config, _messages, _opts -> reply end)
  end

  defp failing_lm do
    stub_lm(
      {:error, %Dsxir.Errors.LM.RequestFailed{model_id: "stub", status: 500, parent_error: :boom}}
    )
  end

  defp good_metric(_e, %Dsxir.Prediction{fields: %{a: a}}, _t) when is_binary(a) do
    if String.starts_with?(a, "good-"), do: 1.0, else: 0.0
  end

  defp run(fun), do: Dsxir.context([lm: {Dsxir.LM.Sycophant, [model: "stub"]}], fun)

  defp trainset, do: Enum.take(QA.trainset_10(), 3)

  test "empty trainset returns {:error, Invalid.Trainset{reason: :empty}}" do
    assert {:error, %Dsxir.Errors.Invalid.Trainset{reason: :empty}} =
             BootstrapRS.compile(Program.new(QA.Prog), [], &good_metric/3, [])
  end

  test "evaluates every candidate and returns the earliest best-scoring program" do
    demo_sensitive_lm()

    run(fn ->
      {:ok, best, stats} =
        BootstrapRS.compile(Program.new(QA.Prog), trainset(), &good_metric/3,
          num_candidate_programs: 2
        )

      assert length(stats.candidates) == 5
      assert stats.candidates |> Enum.map(& &1.seed) |> Enum.sort() == [-3, -2, -1, 0, 1]

      zero_shot = Enum.find(stats.candidates, &(&1.seed == -3))
      assert zero_shot.score == 0.0
      assert Program.get_state(zero_shot.program, :answer).demos == []

      assert stats.best_seed == -2
      assert stats.best_score == 100.0
      assert hd(stats.candidates).seed == -2
      assert best.metadata.compiled_with == BootstrapRS
      assert best.metadata.score == 100.0
      assert Program.get_state(best, :answer).demos != []
    end)
  end

  test "stop_at_score halts once a candidate reaches it" do
    demo_sensitive_lm()

    run(fn ->
      {:ok, _best, stats} =
        BootstrapRS.compile(Program.new(QA.Prog), trainset(), &good_metric/3,
          num_candidate_programs: 4,
          stop_at_score: 100.0
        )

      assert stats.candidates |> Enum.map(& &1.seed) |> Enum.sort() == [-3, -2]
    end)
  end

  test "scores candidates on :valset when given" do
    demo_sensitive_lm()
    parent = self()
    valset = [Dsxir.Example.new(%{q: "valset-q", a: "x"}, input_keys: [:q])]

    metric = fn %Dsxir.Example{data: %{q: q}} = e, p, t ->
      send(parent, {:scored, q})
      good_metric(e, p, t)
    end

    run(fn ->
      {:ok, _best, _stats} =
        BootstrapRS.compile(Program.new(QA.Prog), trainset(), metric,
          num_candidate_programs: 0,
          valset: valset
        )
    end)

    assert_received {:scored, "valset-q"}
  end

  test "shuffled candidates are reproducible per seed and differ from the unshuffled one" do
    stub_lm({:ok, "[[ ## a ## ]]\ngood-x", Dsxir.LM.empty_usage()})
    trainset = QA.trainset_10()

    bootstrapped_by_seed = fn ->
      {:ok, _best, stats} =
        BootstrapRS.compile(Program.new(QA.Prog), trainset, &good_metric/3,
          num_candidate_programs: 6,
          max_labeled_demos: 6
        )

      Map.new(stats.candidates, fn %{seed: seed, program: program} ->
        demos = Program.get_state(program, :answer).demos
        assert length(demos) <= 6
        {seed, for(%{kind: :bootstrapped, example: ex} <- demos, do: ex.data.q)}
      end)
    end

    run(fn ->
      first = bootstrapped_by_seed.()
      assert first == bootstrapped_by_seed.()

      unshuffled = trainset |> Enum.take(4) |> Enum.map(& &1.data.q)
      assert first[-1] == unshuffled

      shuffled = first |> Map.drop([-3, -2, -1]) |> Map.values()
      assert Enum.any?(shuffled, &(&1 != Enum.take(unshuffled, length(&1))))
      assert Enum.all?(shuffled, &(length(&1) in 1..4))
      assert shuffled |> Enum.map(&length/1) |> Enum.uniq() |> length() > 1
    end)
  end

  test "failed scoring rows are counted per candidate" do
    failing_lm()

    run(fn ->
      {:ok, _best, stats} =
        BootstrapRS.compile(Program.new(QA.Prog), trainset(), &good_metric/3,
          num_candidate_programs: 0
        )

      assert stats.best_score == 0.0
      assert Enum.map(stats.candidates, & &1.eval_errors) == [3, 3, 3]
    end)
  end

  test "an inner bootstrap failure fails compile/4 and is an error trial in session mode" do
    failing_lm()
    opts = [num_candidate_programs: 0, max_errors: 0]

    run(fn ->
      assert {:error,
              %Dsxir.Errors.Framework.OptimizerError{optimizer: Dsxir.Optimizer.BootstrapFewShot}} =
               BootstrapRS.compile(Program.new(QA.Prog), trainset(), &good_metric/3, opts)

      {:ok, _best, stats} =
        OptimizerSession.compile(
          BootstrapRS,
          Program.new(QA.Prog),
          trainset(),
          &good_metric/3,
          opts
        )

      assert stats.trials_completed == 2
      assert stats.errors == 1
      assert hd(stats.trial_log).stats == %{seed: -3, eval_errors: 3}
    end)
  end

  test "session mode halts once a candidate reaches stop_at_score" do
    demo_sensitive_lm()

    run(fn ->
      {:ok, _best, stats} =
        OptimizerSession.compile(BootstrapRS, Program.new(QA.Prog), trainset(), &good_metric/3,
          num_candidate_programs: 4,
          stop_at_score: 100.0
        )

      assert stats.trials_completed == 2
    end)
  end

  test "init_session plans one trial per candidate and its state round-trips" do
    assert {:ok, BootstrapRS} = Optimizer.checkpointable?(BootstrapRS)

    {:ok, %Sampler{} = sampler, planned} =
      BootstrapRS.init_session(Program.new(QA.Prog), trainset(), &good_metric/3,
        num_candidate_programs: 2
      )

    assert planned == 5
    {:ok, blob, version} = BootstrapRS.serialize_state(sampler)
    assert {:ok, ^sampler} = BootstrapRS.deserialize_state(blob, version)
  end

  test "OptimizerSession.compile/5 runs every candidate and keeps the best" do
    demo_sensitive_lm()

    run(fn ->
      {:ok, %Program{} = best, stats} =
        OptimizerSession.compile(
          BootstrapRS,
          Program.new(QA.Prog),
          trainset(),
          &good_metric/3,
          num_candidate_programs: 1
        )

      assert stats.trials_completed == 4
      assert stats.errors == 0
      assert stats.best_score == 100.0
      assert Program.get_state(best, :answer).demos != []
    end)
  end
end
