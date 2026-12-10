defmodule Dsxir.Predictor.RLM.Allowlist do
  @moduledoc """
  Extends `Dune.Allowlist.Default` with the four `Dsxir.Predictor.RLM.Bridge`
  functions that the `RLM` helper module calls. Everything else stays under
  the default safe allowlist.
  """
  use Dune.Allowlist, extend: Dune.Allowlist.Default

  allow(Dsxir.Predictor.RLM.Bridge, only: [:llm_query, :llm_query_batched, :submit, :tool])
end
