defmodule Dsxir.ArtifactMediaTest do
  use ExUnit.Case, async: true

  alias Dsxir.Artifact
  alias Dsxir.Program

  defmodule Sig do
    use Dsxir.Signature

    signature do
      input(:photo, Dsxir.Image)
      output(:answer, :string)
    end
  end

  defmodule Prog do
    use Dsxir.Module

    predictor(:qa, Dsxir.Predictor.Predict, signature: Sig)

    def forward(p, inputs), do: call(p, :qa, inputs)
  end

  @tag :tmp_dir
  test "inline image demo round-trips as tagged base64", %{tmp_dir: tmp_dir} do
    image = %Dsxir.Image{data: <<0, 1, 255>>, media_type: "image/png"}
    demo = Dsxir.Example.new(%{photo: image, answer: "yes"}, input_keys: [:photo])

    program = %Program{
      source: Dsxir.Program.Source.Module.new!(Prog),
      predictors: %{qa: %Program.State{demos: [demo]}}
    }

    path = Path.join(tmp_dir, "media.json")

    assert {:ok, ^path} = Artifact.save(program, path)
    json = path |> File.read!() |> Jason.decode!()

    assert [%{"photo" => %{"__dsxir_media__" => "image", "data" => "AAH/"}}] =
             json["predictors"]["qa"]["demos"]

    assert {:ok, loaded} = Artifact.load(Prog, path)

    assert [%Dsxir.Demo{example: %{data: %{photo: ^image}}}] =
             Program.get_state(loaded, :qa).demos
  end

  @tag :tmp_dir
  test "invalid demo media data returns a configuration error", %{tmp_dir: tmp_dir} do
    image = %Dsxir.Image{data: "image bytes", media_type: "image/png"}
    demo = Dsxir.Example.new(%{photo: image, answer: "yes"}, input_keys: [:photo])

    program = %Program{
      source: Dsxir.Program.Source.Module.new!(Prog),
      predictors: %{qa: %Program.State{demos: [demo]}}
    }

    path = Path.join(tmp_dir, "invalid-demo.json")
    assert {:ok, ^path} = Artifact.save(program, path)
    json = path |> File.read!() |> Jason.decode!()
    json = put_in(json, ["predictors", "qa", "demos", Access.at(0), "photo", "data"], "!")
    File.write!(path, Jason.encode!(json))

    assert {:error,
            %Dsxir.Errors.Invalid.Configuration{
              key: :media,
              value: "photo",
              reason: :invalid_media_data
            }} = Artifact.load(Prog, path)
  end

  @tag :tmp_dir
  test "non-binary demo media data returns a configuration error", %{tmp_dir: tmp_dir} do
    image = %Dsxir.Image{data: "image bytes", media_type: "image/png"}
    demo = Dsxir.Example.new(%{photo: image, answer: "yes"}, input_keys: [:photo])

    program = %Program{
      source: Dsxir.Program.Source.Module.new!(Prog),
      predictors: %{qa: %Program.State{demos: [demo]}}
    }

    path = Path.join(tmp_dir, "non-binary-demo.json")
    assert {:ok, ^path} = Artifact.save(program, path)
    json = path |> File.read!() |> Jason.decode!()

    for bad <- [nil, 42] do
      edited = put_in(json, ["predictors", "qa", "demos", Access.at(0), "photo", "data"], bad)
      File.write!(path, Jason.encode!(edited))

      assert {:error,
              %Dsxir.Errors.Invalid.Configuration{key: :media, reason: :invalid_media_data}} =
               Artifact.load(Prog, path)
    end
  end

  @tag :tmp_dir
  test "KNN entry file round-trips", %{tmp_dir: tmp_dir} do
    file = %Dsxir.File{data: "pdf bytes", media_type: "application/pdf", filename: "report.pdf"}
    example = Dsxir.Example.new(%{photo: file, answer: "yes"}, input_keys: [:photo])

    strategy = %Dsxir.DemoStrategy.KNN{
      k: 1,
      embedder: {Dsxir.LM.Sycophant, [model: "test-embed"]},
      embedder_id: "test-embed",
      embed_fields: :all,
      entries: [%Dsxir.DemoStrategy.KNN.Entry{embedding: [1.0], example: example}]
    }

    program = %Program{
      source: Dsxir.Program.Source.Module.new!(Prog),
      predictors: %{qa: %Program.State{demo_strategy: strategy}}
    }

    path = Path.join(tmp_dir, "knn.json")

    assert {:ok, ^path} = Artifact.save(program, path)
    assert {:ok, loaded} = Artifact.load(Prog, path)

    assert [%{example: %{data: %{photo: ^file}}}] =
             Program.get_state(loaded, :qa).demo_strategy.entries
  end

  @tag :tmp_dir
  test "invalid KNN entry media data returns a configuration error", %{tmp_dir: tmp_dir} do
    file = %Dsxir.File{data: "pdf bytes", media_type: "application/pdf"}
    example = Dsxir.Example.new(%{photo: file, answer: "yes"}, input_keys: [:photo])

    strategy = %Dsxir.DemoStrategy.KNN{
      k: 1,
      embedder: {Dsxir.LM.Sycophant, [model: "test-embed"]},
      embedder_id: "test-embed",
      embed_fields: :all,
      entries: [%Dsxir.DemoStrategy.KNN.Entry{embedding: [1.0], example: example}]
    }

    program = %Program{
      source: Dsxir.Program.Source.Module.new!(Prog),
      predictors: %{qa: %Program.State{demo_strategy: strategy}}
    }

    path = Path.join(tmp_dir, "invalid-knn.json")
    assert {:ok, ^path} = Artifact.save(program, path)
    json = path |> File.read!() |> Jason.decode!()

    json =
      put_in(
        json,
        [
          "predictors",
          "qa",
          "demo_strategy",
          "entries",
          Access.at(0),
          "example",
          "photo",
          "data"
        ],
        "!"
      )

    File.write!(path, Jason.encode!(json))

    assert {:error,
            %Dsxir.Errors.Invalid.Configuration{
              key: :media,
              value: "photo",
              reason: :invalid_media_data
            }} = Artifact.load(Prog, path)
  end

  @tag :tmp_dir
  test "invalid runtime demo media data returns a configuration error", %{tmp_dir: tmp_dir} do
    program = Dsxir.Test.Fixtures.RuntimePrograms.linear_chain() |> Program.from_runtime()
    path = Path.join(tmp_dir, "invalid-runtime.json")
    assert {:ok, ^path} = Artifact.save(program, path)
    json = path |> File.read!() |> Jason.decode!()

    json =
      put_in(json, ["predictors", "step1", "demos"], [
        %{"q" => %{"__dsxir_media__" => "image", "data" => "!"}, "answer" => "yes"}
      ])

    File.write!(path, Jason.encode!(json))

    assert {:error,
            %Dsxir.Errors.Invalid.Configuration{
              key: :media,
              value: "q",
              reason: :invalid_media_data
            }} = Artifact.load(Prog, path)
  end

  @tag :tmp_dir
  test "loaded_media_demo_renders_identically", %{tmp_dir: tmp_dir} do
    image = %Dsxir.Image{url: "https://example.test/image.png"}
    demo = Dsxir.Example.new(%{photo: image, answer: "yes"}, input_keys: [:photo])

    program = %Program{
      source: Dsxir.Program.Source.Module.new!(Prog),
      predictors: %{qa: %Program.State{demos: [demo]}}
    }

    path = Path.join(tmp_dir, "url.json")

    assert {:ok, ^path} = Artifact.save(program, path)
    assert {:ok, loaded} = Artifact.load(Prog, path)
    original_demos = Program.get_state(program, :qa).demos
    loaded_demos = Program.get_state(loaded, :qa).demos
    assert [%Dsxir.Demo{example: %{data: %{photo: ^image}}}] = loaded_demos
    assert image.data == nil
    inputs = %{photo: image}

    assert Dsxir.Adapter.Chat.format(Sig, inputs, loaded_demos, []) ==
             Dsxir.Adapter.Chat.format(Sig, inputs, original_demos, [])
  end
end
