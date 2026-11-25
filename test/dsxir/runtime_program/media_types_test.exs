defmodule Dsxir.RuntimeProgram.MediaTypesTest do
  use ExUnit.Case, async: true

  alias Dsxir.RuntimeProgram
  alias Dsxir.RuntimeProgram.Edge
  alias Dsxir.RuntimeProgram.FieldSpec
  alias Dsxir.RuntimeProgram.Node
  alias Dsxir.Signature.Compiled

  defmodule MediaSignature do
    use Dsxir.Signature

    signature do
      input :photo, Dsxir.Image
      input :photos, {:list, Dsxir.Image}
      input :document, Dsxir.File
      output :answer, :string
    end
  end

  defmodule MediaListSignature do
    use Dsxir.Signature

    signature do
      input :photos, {:list, Dsxir.Image}
      input :pages, {:list, Dsxir.File}
      output :answer, :string
    end
  end

  test "list-of-media inputs wired into a module signature reload from the artifact" do
    Code.ensure_loaded!(Dsxir.Predictor.Predict)

    program = %RuntimeProgram{
      id: "module-media",
      version: <<0::256>>,
      inputs: [
        %FieldSpec{name: :photos, type: {:list, Dsxir.Image}},
        %FieldSpec{name: :pages, type: {:list, Dsxir.File}}
      ],
      outputs: [%FieldSpec{name: :answer, type: :string}],
      nodes: [%Node{name: :predict, impl: Dsxir.Predictor.Predict, signature: MediaListSignature}],
      edges: [
        %Edge{from: {:program_input, :photos}, to: {:node, :predict, :photos}},
        %Edge{from: {:program_input, :pages}, to: {:node, :predict, :pages}},
        %Edge{from: {:node, :predict, :answer}, to: {:program_output, :answer}}
      ]
    }

    program = %{program | version: RuntimeProgram.version!(program)}

    restored =
      program
      |> RuntimeProgram.to_artifact_blob()
      |> Jason.encode!()
      |> Jason.decode!()
      |> RuntimeProgram.from_artifact_blob()

    assert [%Node{signature: MediaListSignature}] = restored.nodes
  end

  test "compiled media input types round-trip and image edges validate" do
    Code.ensure_loaded!(Dsxir.Predictor.Predict)

    fields = Dsxir.Signature.Runtime.fields(MediaSignature)
    signature = %Compiled{fields: fields}

    program = %RuntimeProgram{
      id: "media",
      version: <<0::256>>,
      inputs: [
        %FieldSpec{name: :photo, type: "image"},
        %FieldSpec{name: :photos, type: {:list, Dsxir.Image}},
        %FieldSpec{name: :document, type: Dsxir.File}
      ],
      outputs: [%FieldSpec{name: :answer, type: "str"}],
      nodes: [%Node{name: :predict, impl: Dsxir.Predictor.Predict, signature: signature}],
      edges: [
        %Edge{from: {:program_input, :photo}, to: {:node, :predict, :photo}},
        %Edge{from: {:program_input, :photos}, to: {:node, :predict, :photos}},
        %Edge{from: {:program_input, :document}, to: {:node, :predict, :document}},
        %Edge{from: {:node, :predict, :answer}, to: {:program_output, :answer}}
      ]
    }

    assert {:ok, _} = RuntimeProgram.Validator.validate(program)

    blob = RuntimeProgram.to_artifact_blob(program)

    assert [%{"type" => "image"}, %{"type" => "list[image]"}, %{"type" => "file"}] =
             blob["inputs"]

    assert [%{"signature" => %{"fields" => [photo, photos, document | _]}}] = blob["nodes"]
    assert photo["type"] == "image"
    assert photos["type"] == "list[image]"
    assert document["type"] == "file"

    assert {:ok, rebuilt} = RuntimeProgram.from_map(blob)
    assert [%Node{signature: %Compiled{fields: [image, images | _]}}] = rebuilt.nodes
    assert %Zoi.Types.Struct{module: Dsxir.Image} = image.zoi
    assert Dsxir.Media.media_field?(images)
  end

  test "chain of thought compiled signature with an image input round-trips through JSON" do
    Code.ensure_loaded!(Dsxir.Predictor.ChainOfThought)

    program = %RuntimeProgram{
      id: "cot-media",
      version: <<0::256>>,
      inputs: [
        %FieldSpec{name: :photo, type: "image"},
        %FieldSpec{name: :photos, type: {:list, Dsxir.Image}},
        %FieldSpec{name: :document, type: Dsxir.File}
      ],
      outputs: [%FieldSpec{name: :answer, type: :string}],
      nodes: [
        %Node{
          name: :predict,
          impl: Dsxir.Predictor.ChainOfThought,
          signature: Dsxir.Predictor.ChainOfThought.augment(MediaSignature)
        }
      ],
      edges: [
        %Edge{from: {:program_input, :photo}, to: {:node, :predict, :photo}},
        %Edge{from: {:program_input, :photos}, to: {:node, :predict, :photos}},
        %Edge{from: {:program_input, :document}, to: {:node, :predict, :document}},
        %Edge{from: {:node, :predict, :answer}, to: {:program_output, :answer}}
      ]
    }

    program = %{program | version: RuntimeProgram.version!(program)}

    restored =
      program
      |> RuntimeProgram.to_artifact_blob()
      |> Jason.encode!()
      |> Jason.decode!()
      |> RuntimeProgram.from_artifact_blob()

    assert [%Node{signature: %Compiled{fields: fields}}] = restored.nodes

    assert Enum.map(fields, & &1.name) ==
             Enum.map(Dsxir.Predictor.ChainOfThought.augment(MediaSignature).fields, & &1.name)

    fields = Map.new(fields, &{&1.name, &1})
    assert %Zoi.Types.String{} = fields.reasoning.zoi
    assert %Zoi.Types.String{} = fields.answer.zoi
    assert %Zoi.Types.Struct{module: Dsxir.Image} = fields.photo.zoi
  end
end
