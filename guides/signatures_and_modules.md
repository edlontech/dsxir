# Signatures and Modules

Signatures declare a typed input/output contract for a single LM call.
Modules compose one or more signatures into a runnable program.

## Signatures

Declare a typed input/output contract for one LM call:

```elixir
defmodule MyApp.AnswerQuestion do
  use Dsxir.Signature

  signature do
    instruction "Answer the user's question with a single short fact."
    input :question, :string
    output :answer, :string
  end
end
```

String-form signatures are also supported inline at the predictor
declaration site:

```elixir
predictor :foo, Dsxir.Predictor.Predict, signature: "question -> answer"
```

### Multimodal inputs

Declare images and files as input fields, including lists:

```elixir
signature do
  input :photo, Dsxir.Image
  input :pages, {:list, Dsxir.File}
  output :answer, :string
end
```

The equivalent string form is `"photo: image, pages: list[file] -> answer: str"`.
Lists of images use `{:list, Dsxir.Image}` or `list[image]`. Media output fields
are not supported.

Create inputs from local paths, raw bytes, URLs, or a provider file ID:

```elixir
photo = Dsxir.Image.from_path!("photo.png")
photo = Dsxir.Image.from_binary(image_bytes, "image/png")
photo = Dsxir.Image.new("https://example.com/photo.png")
page = Dsxir.File.from_path!("report.pdf")
page = Dsxir.File.from_binary(pdf_bytes, "application/pdf", filename: "report.pdf")
page = Dsxir.File.new(url: "https://example.com/report.pdf", media_type: "application/pdf")
page = Dsxir.File.new(file_id: "file-123", media_type: "application/pdf")
```

Dsxir does not fetch URLs. Download them yourself when the provider needs bytes.
ReqLLM does not support URL-based files; use bytes or a provider file ID instead.
Demos and saved artifacts retain their media inputs.

A media value must be the field value itself or sit in a list holding only
media. Media nested in a map, or in a list mixed with other values, is sent to
the model as base64 text.

## Modules

Compose signatures into a program:

```elixir
defmodule MyApp.QA do
  use Dsxir.Module

  predictor :answer, Dsxir.Predictor.Predict,
    signature: MyApp.AnswerQuestion

  def forward(prog, %{question: q}) do
    call(prog, :answer, %{question: q})
  end
end

prog = Dsxir.Program.new(MyApp.QA)
{_prog, pred} = MyApp.QA.forward(prog, %{question: "Capital of France?"})
pred[:answer]
```
