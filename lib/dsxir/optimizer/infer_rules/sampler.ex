defmodule Dsxir.Optimizer.InferRules.Sampler do
  @moduledoc """
  Persistent state for a `Dsxir.Optimizer.InferRules` session: the per-predictor
  demos from the one `Dsxir.Optimizer.BootstrapFewShot` run that every candidate
  shares. The candidate index is the trial index, and the resolved config is
  rebuilt from the session's persisted optimizer opts on every step, so neither
  is stored here.
  """

  defstruct demos: %{}

  @type t :: %__MODULE__{demos: %{atom() => [Dsxir.Demo.t() | Dsxir.Example.t()]}}
end
