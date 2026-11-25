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

  test "compiled media input types round-trip and image edges validate" do
    Code.ensure_loaded!(Dsxir.Predictor.Predict)

    fields = Dsxir.Signature.Runtime.fields(MediaSignature)

    fields =
      Enum.map(fields, fn field ->
        if field.kind == :output, do: %{field | type: "str"}, else: field
      end)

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
end
