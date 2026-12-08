# Telemetry

Attach handlers to the canonical event vocabulary:

```elixir
:telemetry.attach(
  "my-app-cost-dashboard",
  [:dsxir, :predictor, :stop],
  &MyApp.Telemetry.record_cost/4,
  nil
)
```

Every event auto-merges `Dsxir.Settings.resolve(:metadata, %{})` into
its metadata. Token measurements (`tokens_in`, `tokens_out`, `cost`)
are always present on `[:dsxir, :predictor, :stop]`; their value is
`nil` when the upstream LM did not report usage. See `Dsxir.Telemetry`
for the full event list.

## LM cache

`[:dsxir, :lm, :cache]` fires once per `Dsxir.LM` dispatcher call when
the [LM cache](lm_cache.md) is enabled and the call is not bypassed with
`cache: false`.

- Measurements: `%{system_time: integer()}`.
- Metadata: `%{kind: :text | :object | :embed, outcome: :hit | :miss,
  model: model}` (the configured model, or `nil`), merged over the settings `:metadata` frame.

A hit reports zero cost on the downstream `[:dsxir, :predictor, :stop]`
and `[:dsxir, :lm, :embed, :stop]` events.
