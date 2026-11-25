defmodule Dsxir.Adapter do
  @moduledoc """
  Adapter behaviour: turn a signature + inputs + demos into LM messages, and
  parse the LM response back into a typed field map.

  Two implementations ship in v0:

    * `Dsxir.Adapter.Chat` — `[[ ## marker ## ]]` text protocol, default.
    * `Dsxir.Adapter.Json` — provider-native structured output, added later.

  A message `:content` is a plain string for text-only prompts. When the
  inputs or demos carry `Dsxir.Image` or `Dsxir.File` values, the user message
  content is instead an ordered list of segments: binaries interleaved with the
  media structs, never two binaries in a row. System messages are always
  strings.
  """

  @typedoc "A user message content segment: text or a media value."
  @type segment :: String.t() | Dsxir.Image.t() | Dsxir.File.t()

  @type messages :: [
          %{
            required(:role) => atom(),
            required(:content) => String.t() | [segment()],
            optional(atom()) => any()
          }
        ]
  @type lm_response :: String.t()
  @type signature :: module() | Dsxir.Signature.Compiled.t()

  @type adapter_error ::
          Dsxir.Errors.Adapter.ParseError.t()
          | Dsxir.Errors.Adapter.ZoiValidation.t()
          | Dsxir.Errors.Adapter.FallbackExhausted.t()

  @callback format(signature(), map(), list(), keyword()) :: messages()
  @callback parse(signature(), lm_response() | map(), keyword()) ::
              {:ok, map()} | {:error, adapter_error()}
  @callback lm_mode() :: :text | :object
  @callback format_and_call(signature(), map(), list(), keyword()) ::
              {:ok, map(), Dsxir.LM.usage(), term()}
              | {:fallback, Exception.t()}

  @optional_callbacks [lm_mode: 0, format_and_call: 4]
end
