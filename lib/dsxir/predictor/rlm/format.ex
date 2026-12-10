defmodule Dsxir.Predictor.RLM.Format do
  @moduledoc """
  Builds the text the RLM root LM sees: a description of each input variable
  with a size-limited preview (so long values stay out of the prompt), the
  output of each step, and the history of earlier steps. Pure functions.
  """

  @typedoc "One REPL step of an RLM run."
  @type step :: %{reasoning: String.t(), code: String.t(), output: String.t()}

  @doc """
  Describes each input in `input_names`: its name, type, size and a preview
  capped by `inspect/2` limits. Short values fit in the preview in full; long
  ones are cut.
  """
  @spec variables_info(map(), [atom()]) :: String.t()
  def variables_info(inputs, input_names) do
    Enum.map_join(input_names, "\n\n", fn name -> describe(name, Map.fetch!(inputs, name)) end)
  end

  defp describe(name, value) do
    size =
      case size(value) do
        nil -> []
        n -> ["Size: #{n}#{size_unit(value)}"]
      end

    preview = inspect(value, limit: 20, printable_limit: 500)

    Enum.join(
      ["Variable: `#{name}` (bound in the REPL)", "Type: #{type_name(value)}"] ++
        size ++ ["Preview: #{preview}"],
      "\n"
    )
  end

  defp type_name(v) when is_binary(v), do: "string"
  defp type_name(v) when is_list(v), do: "list"
  defp type_name(v) when is_map(v), do: "map"
  defp type_name(v) when is_integer(v), do: "integer"
  defp type_name(v) when is_float(v), do: "float"
  defp type_name(v) when is_boolean(v), do: "boolean"
  defp type_name(v) when is_atom(v), do: "atom"
  defp type_name(_), do: "term"

  defp size(v) when is_binary(v), do: String.length(v)
  defp size(v) when is_list(v), do: length(v)
  defp size(v) when is_map(v), do: map_size(v)
  defp size(_), do: nil

  defp size_unit(v) when is_binary(v), do: " chars"
  defp size_unit(_), do: " elements"

  @doc """
  The text shown for one step: what the code printed, then `=> <value>` on
  success or `[Error] <type>: <message>` on failure, cut to `max_output_chars`.
  """
  @spec step_output(
          {:ok, %{value: term(), inspected: String.t(), stdio: String.t()}}
          | {:error, %{type: atom(), message: String.t(), stdio: String.t()}},
          pos_integer()
        ) :: String.t()
  def step_output({:ok, %{stdio: stdio, inspected: inspected}}, max_output_chars) do
    join_output(stdio, "=> " <> inspected, max_output_chars)
  end

  def step_output({:error, %{stdio: stdio, type: type, message: message}}, max_output_chars) do
    join_output(stdio, "[Error] #{type}: #{message}", max_output_chars)
  end

  defp join_output("", tail, max), do: truncate(tail, max)

  defp join_output(stdio, tail, max) do
    separator = if String.ends_with?(stdio, "\n"), do: "", else: "\n"
    truncate(stdio <> separator <> tail, max)
  end

  @doc """
  Renders the steps so far for the root LM. Step outputs are shown as stored;
  `step_output/2` has already cut them to size.
  """
  @spec history([step()]) :: String.t()
  def history([]), do: "(no steps yet)"

  def history(trajectory) do
    trajectory
    |> Enum.with_index(1)
    |> Enum.map_join("\n\n", fn {step, i} ->
      """
      === Step #{i} ===
      Reasoning: #{step.reasoning}
      Code:
      ```elixir
      #{step.code}
      ```
      Output:
      #{step.output}\
      """
    end)
  end

  @doc """
  Returns `text` unchanged when it has at most `max_chars` characters;
  otherwise its first `max_chars` characters plus a note on how many were cut.
  """
  @spec truncate(String.t(), pos_integer()) :: String.t()
  def truncate(text, max_chars) do
    case String.length(text) - max_chars do
      over when over > 0 ->
        String.slice(text, 0, max_chars) <> "\n... (#{over} more chars truncated)"

      _ ->
        text
    end
  end
end
