defmodule Dsxir.Optimizer.BootstrapFewShotWithRandomSearch do
  @moduledoc """
  Random search over few-shot demo sets. Port of DSPy's
  `BootstrapFewShotWithRandomSearch` (a.k.a. `BootstrapRS`).

  Builds `num_candidate_programs + 3` candidate programs, scores each on the
  valset with `Dsxir.Evaluate`, and returns the best one. Candidates are
  identified by a seed:

    * `-3` - zero-shot: the student with every predictor's demos cleared.
    * `-2` - labeled only: `Dsxir.Optimizer.LabeledFewShot` with
      `:max_labeled_demos`.
    * `-1` - `Dsxir.Optimizer.BootstrapFewShot` over the unshuffled trainset
      with the full `:max_bootstrapped_demos`.
    * `0..num_candidate_programs - 1` - `BootstrapFewShot` over the trainset
      shuffled by the seed, with a seed-chosen bootstrapped demo count in
      `1..max_bootstrapped_demos`. Shuffle and count are reproducible per seed.

  Ties keep the earliest candidate.

  ## Options

    * `:num_candidate_programs` (default `16`) - number of shuffled candidates.
    * `:max_bootstrapped_demos` (default `4`) - must be `>= 1`.
    * `:max_labeled_demos` (default `16`) - labeled demos for the labeled-only
      candidate, and the per-predictor demo cap for bootstrap candidates:
      they get `max_labeled_demos` minus their bootstrapped demo count as
      labeled demos. A labeled demo may repeat a bootstrapped example.
    * `:max_rounds`, `:threshold`, `:max_errors` - forwarded to
      `BootstrapFewShot` (its defaults apply when absent).
    * `:valset` (default: the trainset) - examples used to score candidates.
    * `:num_threads` (default `System.schedulers_online/0`) - eval fan-out.
    * `:stop_at_score` (default `nil`) - stop once a candidate scores at or
      above this value.

  Scores use the `Dsxir.EvaluationResult` scale (`0.0..100.0`).

  ## Returned stats

      %{
        best_seed: integer(),
        best_score: float(),
        candidates: [
          %{
            seed: integer(),
            score: float(),
            eval_errors: non_neg_integer(),
            program: Dsxir.Program.t()
          }
        ]
      }

  `candidates` is sorted by score, best first, so the top-k programs can feed
  an ensemble. `eval_errors` counts the valset rows that failed while scoring
  the candidate. A failed row scores `0.0`, so a non-zero count means the
  score is lower than the candidate deserves.

  ## Errors

  When an inner `BootstrapFewShot` run fails (too many per-example errors),
  `compile/4` returns that error. In session mode the candidate becomes a
  `status: :error` trial instead.

  ## Session mode

  `Dsxir.OptimizerSession.compile(BootstrapFewShotWithRandomSearch, ...)` runs
  one candidate per `step/6`, halting with `:candidates_exhausted` or
  `:stop_at_score`. Each trial's `stats` carries `:seed` and, when scored,
  `:eval_errors`.
  """

  @behaviour Dsxir.Optimizer

  alias Dsxir.Errors
  alias Dsxir.Optimizer.BootstrapFewShot
  alias Dsxir.Optimizer.BootstrapFewShotWithRandomSearch.Sampler
  alias Dsxir.Optimizer.COPRO.Evaluator
  alias Dsxir.Optimizer.LabeledFewShot
  alias Dsxir.Program
  alias Dsxir.Telemetry

  @default_num_candidate_programs 16
  @default_max_bootstrapped_demos 4
  @default_max_labeled_demos 16

  @impl Dsxir.Optimizer
  def compile(_student, [], _metric, _opts) do
    {:error, %Errors.Invalid.Trainset{reason: :empty, example: nil}}
  end

  def compile(%Program{} = student, trainset, metric, opts)
      when is_list(trainset) and is_function(metric, 3) and is_list(opts) do
    with :ok <- validate_trainset(trainset) do
      cfg = config(opts)
      start = System.monotonic_time()
      meta = %{optimizer: __MODULE__, trainset_size: length(trainset), error_class: nil}
      Telemetry.emit(Telemetry.optimizer_start(), %{system_time: System.system_time()}, meta)

      case run_all(student, trainset, metric, cfg) do
        {:ok, candidates} ->
          best = Enum.max_by(candidates, & &1.score)
          duration = System.monotonic_time() - start

          Telemetry.emit(
            Telemetry.optimizer_stop(),
            %{duration: duration, score: best.score},
            meta
          )

          stats = %{
            best_seed: best.seed,
            best_score: best.score,
            candidates: Enum.sort_by(candidates, & &1.score, :desc)
          }

          {:ok, best.program, stats}

        {:error, err} ->
          duration = System.monotonic_time() - start

          Telemetry.emit(
            Telemetry.optimizer_stop(),
            %{duration: duration, score: nil},
            %{meta | error_class: Errors.class_of(err)}
          )

          {:error, err}
      end
    end
  end

  defp run_all(student, trainset, metric, cfg) do
    cfg
    |> seeds()
    |> Enum.reduce_while({:ok, []}, fn seed, {:ok, acc} ->
      seed
      |> run_candidate(student, trainset, metric, cfg)
      |> collect(seed, acc, cfg)
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  defp collect({:ok, program, score, eval_errors}, seed, acc, cfg) do
    acc = [%{seed: seed, score: score, eval_errors: eval_errors, program: program} | acc]
    if stop?(score, cfg), do: {:halt, {:ok, acc}}, else: {:cont, {:ok, acc}}
  end

  defp collect({:error, _} = err, _seed, _acc, _cfg), do: {:halt, err}

  defp config(opts) do
    %{
      num_candidate_programs:
        Keyword.get(opts, :num_candidate_programs, @default_num_candidate_programs),
      max_bootstrapped_demos:
        Keyword.get(opts, :max_bootstrapped_demos, @default_max_bootstrapped_demos),
      max_labeled_demos: Keyword.get(opts, :max_labeled_demos, @default_max_labeled_demos),
      bootstrap_opts: Keyword.take(opts, [:max_rounds, :threshold, :max_errors]),
      valset: Keyword.get(opts, :valset),
      num_threads: Keyword.get(opts, :num_threads, System.schedulers_online()),
      stop_at_score: Keyword.get(opts, :stop_at_score)
    }
  end

  defp seeds(cfg), do: Enum.to_list(-3..(cfg.num_candidate_programs - 1)//1)

  defp stop?(_score, %{stop_at_score: nil}), do: false
  defp stop?(score, %{stop_at_score: target}), do: score >= target

  defp validate_trainset(trainset) do
    case Enum.find(trainset, fn ex -> not match?(%Dsxir.Example{}, ex) end) do
      nil -> :ok
      offender -> {:error, %Errors.Invalid.Trainset{reason: :not_an_example, example: offender}}
    end
  end

  defp run_candidate(seed, student, trainset, metric, cfg) do
    with {:ok, program} <- build_candidate(seed, student, trainset, metric, cfg) do
      {:ok, score, errors} = Evaluator.run(program, cfg.valset || trainset, metric, cfg)
      {:ok, stamp_metadata(program, trainset, score), score, errors.count}
    end
  end

  defp build_candidate(-3, %Program{predictors: predictors} = student, _trainset, _metric, _cfg) do
    {:ok,
     %{student | predictors: Map.new(predictors, fn {name, s} -> {name, %{s | demos: []}} end)}}
  end

  defp build_candidate(-2, student, trainset, metric, cfg) do
    case LabeledFewShot.compile(student, trainset, metric,
           max_labeled_demos: cfg.max_labeled_demos
         ) do
      {:ok, program, _stats} -> {:ok, program}
      err -> err
    end
  end

  defp build_candidate(-1, student, trainset, metric, cfg) do
    bootstrap(student, trainset, metric, cfg, cfg.max_bootstrapped_demos)
  end

  defp build_candidate(seed, student, trainset, metric, cfg) when seed >= 0 do
    {shuffled, rng} = shuffle(trainset, :rand.seed_s(:exsss, seed))
    {size, _rng} = :rand.uniform_s(cfg.max_bootstrapped_demos, rng)
    bootstrap(student, shuffled, metric, cfg, size)
  end

  defp bootstrap(student, trainset, metric, cfg, max_bootstrapped) do
    opts =
      [
        max_bootstrapped_demos: max_bootstrapped,
        max_labeled_demos: max(cfg.max_labeled_demos - max_bootstrapped, 0)
      ] ++ cfg.bootstrap_opts

    case BootstrapFewShot.compile(student, trainset, metric, opts) do
      {:ok, program, _stats} -> {:ok, program}
      err -> err
    end
  end

  defp shuffle(list, rng) do
    {keyed, rng} =
      Enum.map_reduce(list, rng, fn item, acc ->
        {key, acc} = :rand.uniform_s(acc)
        {{key, item}, acc}
      end)

    {keyed |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)), rng}
  end

  defp stamp_metadata(%Program{} = prog, trainset, score) do
    metadata =
      prog.metadata
      |> Map.put(:compiled_with, __MODULE__)
      |> Map.put(:score, score)
      |> Map.put(:trainset_hash, trainset_hash(trainset))

    %{prog | metadata: metadata}
  end

  defp trainset_hash(trainset) do
    :crypto.hash(:sha256, :erlang.term_to_binary(trainset)) |> Base.encode16(case: :lower)
  end

  @impl Dsxir.Optimizer
  @doc """
  Prepare a resumable random-search session. Plans one trial per candidate
  seed (`num_candidate_programs + 3`).
  """
  @spec init_session(Program.t(), [Dsxir.Example.t()], Dsxir.Metric.t(), keyword()) ::
          {:ok, Sampler.t(), pos_integer()} | {:error, Exception.t()}
  def init_session(_student, [], _metric, _opts) do
    {:error, %Errors.Invalid.Trainset{reason: :empty, example: nil}}
  end

  def init_session(%Program{}, trainset, metric, opts)
      when is_list(trainset) and is_function(metric, 3) and is_list(opts) do
    with :ok <- validate_trainset(trainset) do
      seeds = opts |> config() |> seeds()
      {:ok, %Sampler{seeds_remaining: seeds}, length(seeds)}
    end
  end

  @impl Dsxir.Optimizer
  @doc """
  Build and score the next candidate. Halts with `:stop_at_score` once a
  previous candidate reached `:stop_at_score`, and with `:candidates_exhausted`
  when no seeds remain.
  """
  @spec step(
          Sampler.t(),
          non_neg_integer(),
          Program.t(),
          [Dsxir.Example.t()],
          Dsxir.Metric.t(),
          keyword()
        ) :: {:cont, Sampler.t(), map()} | {:halt, Sampler.t(), atom()}
  def step(%Sampler{} = sampler, trial_idx, program, trainset, metric, opts) do
    cfg = config(opts)

    cond do
      sampler.best_score != nil and stop?(sampler.best_score, cfg) ->
        {:halt, sampler, :stop_at_score}

      sampler.seeds_remaining == [] ->
        {:halt, sampler, :candidates_exhausted}

      true ->
        run_step(sampler, trial_idx, program, trainset, metric, cfg)
    end
  end

  defp run_step(
         %Sampler{seeds_remaining: [seed | rest]} = sampler,
         trial_idx,
         program,
         trainset,
         metric,
         cfg
       ) do
    start = System.monotonic_time(:millisecond)
    result = run_candidate(seed, program, trainset, metric, cfg)
    duration = System.monotonic_time(:millisecond) - start
    sampler = %{sampler | seeds_remaining: rest}

    base = %{
      trial_idx: trial_idx,
      candidate_id: "brs-seed#{seed}",
      duration_ms: duration,
      stats: %{seed: seed}
    }

    case result do
      {:ok, candidate, score, eval_errors} ->
        best = if sampler.best_score == nil, do: score, else: max(score, sampler.best_score)

        trial =
          Map.merge(base, %{
            score: score,
            stats: %{seed: seed, eval_errors: eval_errors},
            status: :ok,
            error: nil,
            error_class: nil,
            candidate_program: candidate
          })

        {:cont, %{sampler | best_score: best}, trial}

      {:error, err} ->
        trial =
          Map.merge(base, %{
            score: nil,
            status: :error,
            error: err,
            error_class: Errors.class_of(err),
            candidate_program: nil
          })

        {:cont, sampler, trial}
    end
  end

  @impl Dsxir.Optimizer
  @spec serialize_state(Sampler.t()) :: {:ok, binary(), 1}
  def serialize_state(%Sampler{} = sampler) do
    {:ok, :erlang.term_to_binary(sampler, [:deterministic]), 1}
  end

  @impl Dsxir.Optimizer
  @spec deserialize_state(binary(), pos_integer()) ::
          {:ok, Sampler.t()} | {:error, :version_mismatch | {:bad_sampler_shape, term()}}
  def deserialize_state(blob, 1) when is_binary(blob) do
    case :erlang.binary_to_term(blob, [:safe]) do
      %Sampler{} = sampler -> {:ok, sampler}
      other -> {:error, {:bad_sampler_shape, other}}
    end
  end

  def deserialize_state(_blob, _version), do: {:error, :version_mismatch}
end
