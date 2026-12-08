defmodule Dsxir.Optimizer.ProposerCacheTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Dsxir.Optimizer.COPRO.Proposer.Basic
  alias Dsxir.Optimizer.COPRO.Proposer.GivenAttempts
  alias Dsxir.Optimizer.MIPROv2.Proposer.DatasetSummarizer
  alias Dsxir.Optimizer.MIPROv2.Proposer.Grounded
  alias Dsxir.Optimizer.MIPROv2.Proposer.ProgramSummarizer
  alias Dsxir.Test.Fixtures.AnswerProgram
  alias Dsxir.Test.Fixtures.AnswerQuestion

  @moduletag :tmp_dir

  @lm {Dsxir.LM.Sycophant, [model: "stub"]}

  setup :set_mimic_from_context

  setup %{tmp_dir: dir} do
    stub(Application, :get_env, fn
      :dsxir, Dsxir.LM.Cache, _default -> [enabled: true, dir: dir]
      app, key, default -> call_original(Application, :get_env, [app, key, default])
    end)

    parent = self()

    stub(Dsxir.LM.Sycophant, :generate_text, fn _config, _msgs, opts ->
      send(parent, {:impl_called, opts})
      {:ok, "1. Be precise.\n2. Cite sources.", Dsxir.LM.empty_usage()}
    end)

    :ok
  end

  defp decl, do: %{name: :answer, signature: AnswerQuestion}

  defp impl_calls(count \\ 0) do
    receive do
      {:impl_called, _} -> impl_calls(count + 1)
    after
      0 -> count
    end
  end

  defp proposers do
    trainset =
      for i <- 1..4,
          do: Dsxir.Example.new(%{question: "q#{i}", answer: "a#{i}"}, input_keys: [:question])

    decls = Dsxir.Program.Source.predictors(Dsxir.Program.Source.Module.new!(AnswerProgram))

    [
      copro_basic: fn ->
        Basic.run(%{
          kind: :basic,
          decl: decl(),
          current_instruction: "Answer.",
          n: 3,
          temperature: 1.0,
          lm: @lm
        })
      end,
      copro_given_attempts: fn ->
        GivenAttempts.run(%{
          kind: :given_attempts,
          decl: decl(),
          attempts: [%{instruction: "Best.", score: 0.9}],
          n: 3,
          temperature: 1.2,
          lm: @lm
        })
      end,
      miprov2_grounded: fn ->
        Grounded.run(%{
          program_summary: "p",
          dataset_summary: "d",
          predictor_decl: decl(),
          tip: nil,
          n_candidates: 2,
          lm: @lm
        })
      end,
      miprov2_dataset_summarizer: fn -> DatasetSummarizer.run(trainset, @lm, sample_size: 2) end,
      miprov2_program_summarizer: fn -> ProgramSummarizer.run(decls, @lm) end
    ]
  end

  for name <- [
        :copro_basic,
        :copro_given_attempts,
        :miprov2_grounded,
        :miprov2_dataset_summarizer,
        :miprov2_program_summarizer
      ] do
    test "#{name}: a repeat call is served from the cache" do
      run = Keyword.fetch!(proposers(), unquote(name))

      assert {:ok, first} = run.()
      assert {:ok, ^first} = run.()
      assert impl_calls() == 1
    end

    test "#{name}: cache: false in a context frame reaches the impl every time" do
      run = Keyword.fetch!(proposers(), unquote(name))

      Dsxir.context([cache: false], fn ->
        run.()
        run.()
      end)

      assert impl_calls() == 2
    end
  end

  test "COPRO still forwards its temperature to the impl" do
    Keyword.fetch!(proposers(), :copro_given_attempts).()
    assert_received {:impl_called, opts}
    assert opts[:temperature] == 1.2
  end
end
