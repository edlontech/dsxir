defmodule Dsxir.Integration.RLMLiveTest do
  use ExUnit.Case, async: false

  @moduletag :integration

  alias Dsxir.Predictor.RLM

  defmodule NeedleSig do
    use Dsxir.Signature

    signature do
      instruction "Answer the question using the context."
      input :context, :string
      input :query, :string
      output :answer, :string
    end
  end

  test "finds a marker hidden in about 1MB of filler" do
    api_key = System.fetch_env!("OPENAI_API_KEY")

    filler = for i <- 1..20_000, do: "Line #{i}: nothing of interest happens here today."
    needle_at = :rand.uniform(length(filler)) - 1
    context = filler |> List.insert_at(needle_at, "The secret code is 7342.") |> Enum.join("\n")
    assert String.length(context) > 1_000_000

    Dsxir.Settings.context(
      [lm: {Dsxir.LM.Sycophant, [model: "openai:gpt-5.4-mini", api_key: api_key]}],
      fn ->
        {_pstate, prediction} =
          RLM.forward(
            %Dsxir.Program.State{},
            NeedleSig,
            %{context: context, query: "What is the secret code?"},
            max_iters: 10
          )

        assert prediction.fields.answer =~ "7342"
      end
    )
  end
end
