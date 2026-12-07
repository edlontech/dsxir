defmodule Dsxir.Optimizer.BootstrapFewShotWithRandomSearch.Sampler do
  @moduledoc """
  Persistent state for a `Dsxir.Optimizer.BootstrapFewShotWithRandomSearch`
  session: the candidate seeds still to run and the best score seen so far
  (used for `:stop_at_score`). The resolved config is rebuilt from the
  session's persisted optimizer opts on every step, so it is not stored here.
  """

  defstruct seeds_remaining: [], best_score: nil

  @type t :: %__MODULE__{
          seeds_remaining: [integer()],
          best_score: nil | float()
        }
end
