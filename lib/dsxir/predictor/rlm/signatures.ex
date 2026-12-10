defmodule Dsxir.Predictor.RLM.Signatures do
  @moduledoc """
  Builds the two synthetic signatures `Dsxir.Predictor.RLM` drives, the way
  `Dsxir.Predictor.CodeExec.Signatures` does for ProgramOfThought and CodeAct.

    * `action/2`: the root LM's step. It sees a description of the input
      variables, the history of earlier steps and the step number, and writes
      reasoning plus Elixir code. The user's input fields are not part of it,
      so the root LM never sees their values.
    * `extract/1`: the fallback when the step limit runs out. It reads the
      variable descriptions and the history and produces the user's outputs.

  Both builders take the user's original signature.
  """

  alias Dsxir.Primitives.Tool
  alias Dsxir.Signature.Compiled
  alias Dsxir.Signature.Field
  alias Dsxir.Signature.Runtime

  @action_template """
  You are tasked with producing the following outputs given the inputs {inputs}:
  {output_fields}

  You have access to a sandboxed Elixir REPL. Write Elixir code and it will be executed. You will see the output, then write more code based on what you learned. This is an iterative process.

  Available:
  - Variables: {inputs} (your input data, already bound)
  - `RLM.llm_query(prompt)` - query a sub-LLM (~500K char capacity) for semantic analysis; returns a string
  - `RLM.llm_query_batched(prompts)` - query a list of prompts concurrently (much faster for multiple queries); returns a list of strings in the same order
  - `IO.puts/1` and `IO.inspect/1` - ALWAYS print to see results; the value of the last expression is also shown
  - `RLM.submit(%{{final_output_names}})` - submit the final outputs when done, as a map keyed by output name

  Sandbox rules: variables you bind persist between steps. Processes, Task, File, network and atom creation are not available. Each code block is limited to 5000 characters and must finish within the time limit.

  IMPORTANT: This is ITERATIVE. Each code block you write will execute, you'll see the output, then you decide what to do next. Do NOT try to solve everything in one step.

  1. EXPLORE FIRST - Look at your data before processing it. Print samples, check types and lengths, understand the structure.
  2. ITERATE - Write small code snippets, observe outputs, then decide next steps.
  3. VERIFY BEFORE SUBMITTING - If results seem wrong (zeros, empty, unexpected), reconsider your approach.
  4. USE RLM.llm_query FOR SEMANTICS - String matching finds WHERE things are; the sub-LLM understands WHAT things mean.
  5. MINIMIZE RETYPING - When values are long or precise (IDs, numbers, quotes), access them through variables instead of retyping them.
  6. SUBMIT ONLY AFTER SEEING OUTPUTS - Call RLM.submit in a later step than the code whose output you need to check.

  You have max {max_llm_calls} sub-LLM calls. When done, call RLM.submit with your outputs.\
  """

  @extract_instruction "Based on the REPL trajectory, extract the final outputs now. " <>
                         "Review your trajectory to see what information you gathered and " <>
                         "what values you computed, then provide the final outputs."

  @doc """
  The action signature. Opts: `:max_llm_calls` (required) and `:tools`
  (`[Dsxir.Primitives.Tool.t()]`, default `[]`).
  """
  @spec action(Runtime.signature(), keyword()) :: Compiled.t()
  def action(signature, opts) do
    inputs = Enum.map_join(Runtime.inputs(signature), ", ", &"`#{&1.name}`")
    outputs = Runtime.outputs(signature)

    body =
      @action_template
      |> String.replace("{inputs}", inputs)
      |> String.replace(
        "{final_output_names}",
        Enum.map_join(outputs, ", ", &"#{&1.name}: ...")
      )
      |> String.replace(
        "{max_llm_calls}",
        Integer.to_string(Keyword.fetch!(opts, :max_llm_calls))
      )
      |> String.replace("{output_fields}", Enum.map_join(outputs, "\n", &output_line/1))

    %Compiled{
      fields: [
        string_field(
          :variables_info,
          :input,
          "Metadata about the variables available in the REPL"
        ),
        string_field(:repl_history, :input, "Your REPL steps so far"),
        string_field(:iteration, :input, "Current step number out of the maximum, e.g. 3/20"),
        string_field(:reasoning, :output, "A short plan for the next action."),
        string_field(:code, :output, "Elixir code to execute.")
      ],
      instruction:
        prefix(Runtime.instruction(signature)) <> body <> tools_doc(opts[:tools] || []),
      source: {:rlm_action, signature}
    }
  end

  @doc "The extract signature: variable descriptions and history in, the user's outputs out."
  @spec extract(Runtime.signature()) :: Compiled.t()
  def extract(signature) do
    objective =
      case Runtime.instruction(signature) do
        text when text in [nil, ""] -> ""
        text -> "The trajectory was generated with the following objective:\n" <> text <> "\n\n"
      end

    %Compiled{
      fields:
        [
          string_field(
            :variables_info,
            :input,
            "Metadata about the variables available in the REPL"
          ),
          string_field(:repl_history, :input, "Your REPL steps so far")
        ] ++ Runtime.outputs(signature),
      instruction: objective <> @extract_instruction,
      source: {:rlm_extract, signature}
    }
  end

  defp prefix(instruction) when instruction in [nil, ""], do: ""
  defp prefix(instruction), do: instruction <> "\n\n"

  defp output_line(%Field{name: name} = field), do: "- #{name}: #{type_text(field)}"

  # JSON schema where Zoi can produce one; the declared type otherwise (Zoi
  # raises for some schemas, such as `Zoi.atom()`).
  defp type_text(%Field{zoi: zoi, type: type}) do
    case Zoi.to_json_schema(zoi) do
      %{} = schema -> schema |> Map.delete(:"$schema") |> Jason.encode!()
      _ -> declared_type(type)
    end
  rescue
    ArgumentError -> declared_type(type)
  end

  defp declared_type(type) when is_atom(type), do: Atom.to_string(type)
  defp declared_type(type), do: inspect(type)

  defp tools_doc([]), do: ""

  defp tools_doc(tools) do
    lines = Enum.map_join(tools, "\n", fn %Tool{name: n, description: d} -> "- #{n}: #{d}" end)

    "\n\nAdditional tools: call them with `RLM.tool(name, args)`, where `name` is a string " <>
      "and `args` is a map. They return strings.\n" <> lines
  end

  defp string_field(name, kind, desc) do
    %Field{name: name, type: :string, zoi: Zoi.string(), kind: kind, desc: desc}
  end
end
