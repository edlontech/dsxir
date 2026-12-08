# LM Cache

dsxir can cache LM responses on disk. When it is on, an identical request
(same LM impl, config, credentials, messages and request options) is
answered from a file instead of the provider, at zero cost. Entries
survive restarts, so re-running a script, an evaluation or an optimizer
compile does not pay for the same calls twice.

The cache covers every call that goes through `Dsxir.LM`:
`generate_text` (including streaming), `generate_object` and `embed`.

## Enabling it

The cache is off by default. Turn it on in application config:

```elixir
# config/dev.exs
config :dsxir, Dsxir.LM.Cache, enabled: true
```

| Key | Default | Meaning |
|---|---|---|
| `:enabled` | `false` | Master switch |
| `:dir` | `:filename.basedir(:user_cache, "dsxir")/lm` | Cache directory (e.g. `~/Library/Caches/dsxir/lm` on macOS) |

Both keys are read at call time. The cache is meant for development and
optimizer reruns; it has no TTL, size limit or eviction.

## What a hit looks like

- The call returns the stored payload with `Dsxir.Cost.zero()`, so
  `Dsxir.Cost.track/1` and the `[:dsxir, :predictor, :stop]` and
  `[:dsxir, :lm, :embed, :stop]` events report no cost.
- A streaming caller still gets chunks, but the whole text arrives as one
  `:text_delta`, followed by a zero `:usage` and `:done`.
- Every enabled, non-bypassed call emits `[:dsxir, :lm, :cache]` with
  `outcome: :hit | :miss`. See [Telemetry](telemetry.md).
- Errors are never cached.

## Bypassing it

`cache: false` skips the cache (no read, no write) at any of three levels:

```elixir
# per call
Dsxir.LM.generate_text(messages, cache: false)

# in the LM config tuple
Dsxir.context([lm: {Dsxir.LM.Sycophant, [model: "openai:gpt-5.4-mini", cache: false]}], fn -> ... end)

# for a whole scope
Dsxir.context([cache: false], fn -> ... end)
```

## Clearing it

```elixir
Dsxir.LM.Cache.clear()
```

`clear/0` deletes files named like cache entries
(`<2 hex chars>/<64 hex chars>.bin`) under the configured `:dir`. Give the
cache a directory of its own.

## What is stored, and tenants

- Only **responses** are written to disk, unencrypted. Requests (prompts,
  config, credentials) exist on disk only as the SHA-256 hash in the file
  name. Treat the cache directory as sensitive if your responses are.
- Keys include the credentials passed in the LM config or call opts
  (`:api_key`, `:base_url`, `:headers`), the model and the sampling
  params, so tenants with different explicit keys never share entries.
  Credentials a provider library reads from the environment are **not**
  part of the key: two deployments sharing one cache directory with
  different environment keys can share entries. Pass tenant credentials
  explicitly in the `:lm` config, or bypass the cache with `cache: false`.
- Tenants whose hashed inputs all match (same explicit credentials,
  model, sampling params and prompt) can share an entry.
- Rotating an explicitly supplied key starts a fresh set of entries
  (rotating an environment-only key does not change the cache key); old ones stay until
  `clear/0`.

## Things to know

- **Bad responses replay too.** A cached response that fails adapter
  parsing fails the same way on every rerun until you call `clear/0`.
- **Reruns are only free when the run is deterministic.** Use the same
  seed and trainset. Anything that draws from unseeded `:rand` (for
  example `BootstrapFewShot` labeled demos without `:deterministic`)
  changes the prompts, and changed prompts miss the cache.
- **Optimizer sampling is deterministic.** Optimizers and sampling
  wrappers no longer send `cache: false` with a random nonce. Each sample
  carries a deterministic `_dsxir_nonce` instead (bootstrap round,
  BestOfN/Refine attempt, SIMBA trajectory pair, GEPA trial), so samples
  stay distinct within a run and replay from the cache on a rerun.
  `BootstrapFewShot` runs its first round on the plain LM, and
  `:diversity_temperature` applies from round 2 on. These changes apply
  whether or not the cache is enabled.
