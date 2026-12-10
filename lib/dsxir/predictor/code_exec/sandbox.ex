defmodule Dsxir.Predictor.CodeExec.Sandbox do
  @moduledoc """
  Wraps `Dune.Session.eval_string/3`. The only module in dsxir that references `Dune`.

  Inputs are bound as variables of a `Dune.Session`, so generated code
  references the signature's input fields by name. The value of the last
  expression is the result.

  Binding values go into the sandbox as terms, not as source code, so inputs of
  any size work: they do not count toward Dune's code length limit and are not
  cut by `inspect/1`. This sets the session's `bindings` field, which Dune
  documents as private; `Dune.Session` has no public way to seed bindings.
  Bound anonymous functions would be callable from sandboxed code with full
  privileges, so callers must bind data only.

  ## Recognised opts

  The following keys are forwarded to Dune; all other keys are ignored:
  `exec_timeout`, `max_heap_size`, `max_reductions`, `atom_pool_size`, and
  `allowlist`.
  """

  @default_opts [
    exec_timeout: 5_000,
    max_heap_size: 200_000,
    max_reductions: 30_000_000,
    atom_pool_size: 5_000,
    allowlist: Dune.Allowlist.Default
  ]

  @doc """
  Evaluates `code` in the Dune sandbox with `bindings` bound as variables.

  Returns `{:ok, %{value, inspected, stdio}}` on success, or
  `{:error, %{type, message, stdio}}` where `type` is the Dune failure type
  (`:restricted`, `:timeout`, `:exception`, `:parsing`, `:memory`,
  `:reductions`, etc.).
  """
  @spec eval(String.t(), keyword(), keyword()) ::
          {:ok, %{value: term(), inspected: String.t(), stdio: String.t()}}
          | {:error, %{type: atom(), message: String.t(), stdio: String.t()}}
  def eval(code, bindings, opts) when is_binary(code) do
    session = %{Dune.Session.new() | bindings: bindings}

    case Dune.Session.eval_string(session, code, dune_opts(opts)).last_result do
      %Dune.Success{value: value, inspected: inspected, stdio: stdio} ->
        {:ok, %{value: value, inspected: inspected, stdio: stdio}}

      %Dune.Failure{type: type, message: message, stdio: stdio} ->
        {:error, %{type: type, message: message, stdio: stdio}}
    end
  end

  defp dune_opts(opts) do
    merged = Keyword.merge(@default_opts, opts)

    [
      timeout: merged[:exec_timeout],
      max_heap_size: merged[:max_heap_size],
      max_reductions: merged[:max_reductions],
      atom_pool_size: merged[:atom_pool_size],
      allowlist: merged[:allowlist]
    ]
  end
end
