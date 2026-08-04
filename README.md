# Joken JWKS

[![CI](https://github.com/nomasystems/elixir-joken-jwks/actions/workflows/ci.yaml/badge.svg)](https://github.com/nomasystems/elixir-joken-jwks/actions/workflows/ci.yaml)
[![License](https://img.shields.io/github/license/nomasystems/elixir-joken-jwks.svg)](https://github.com/nomasystems/elixir-joken-jwks/blob/v2/LICENSE)
[![Last Updated](https://img.shields.io/github/last-commit/nomasystems/elixir-joken-jwks.svg)](https://github.com/nomasystems/elixir-joken-jwks/commits/v2)

A `Joken.Hooks` implementation that verifies JWTs with the public keys published in a JWKS (JSON Web Key Set). Keys are cached per source and refreshed in the background; you supply the function that fetches the document.

## Usage

Start a cache source under your supervision tree, one per JWKS provider.
`:fetch` is an arity-zero function returning the *JSON* JWKS document.
Use the HTTP client library of your choice.

```elixir
defmodule MyApp.Application do
  use Application

  @impl true
  def start(_type, _arguments) do
    children = [
      {JokenJwks.Cache, name: :auth_provider, fetch: &MyApp.JWKS.fetch/0}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: MyApp.Supervisor)
  end
end

defmodule MyApp.JWKS do
  @jwks_uri "https://example.com/.well-known/jwks.json"

  # Here we use `Req` - anything that returns a JSON-style map will do!
  def fetch, do: {:ok, Req.get!(@jwks_uri, http_errors: :raise).body}
end
```

Then point the hook at that source:

```elixir
defmodule MyApp.Token do
  use Joken.Config

  add_hook(
    JokenJwks,
    resolver: {JokenJwks.JWKSetResolver, source: :auth_provider}
  )
end
```

```elixir
iex> MyApp.Token.verify_and_validate(token)
{:ok, %{"sub" => "1234567890"}}

iex> MyApp.Token.verify_and_validate(token_signed_with_a_retired_key)
{:error, :no_matching_signing_key}
```

## Installation

Not published to Hex for now. Depend on the `v2` branch:

```elixir
def deps do
  [
    {:joken_jwks, github: "nomasystems/elixir-joken-jwks", branch: "v2"}
  ]
end
```

This branch needs a Joken that can build a signer from a `%JOSE.JWK{}` struct, which is not yet upstream. If your application also depends on `:joken` directly, point it at the fork:

```elixir
{:joken, github: "nomasystems/elixir-joken", branch: "feature/signer-create-jose-jwk", override: true}
```

## Architecture

- **`JokenJwks.Cache`** — one named process per JWKS source. Owns fetching, refresh scheduling, and a table of cached keys.
- **`JokenJwks.JWKSet`** — turns a JSON JWKS document into `JokenJwks.Candidate` structs.
- **`JokenJwks.JWKSetResolver`** — a `JokenJwks.Resolver` implementation: reads the protected header, enforces the configured algorithm policy, looks the `kid` up in a cache source, and builds the `Joken.Signer`.
- **`JokenJwks`** — the `Joken.Hooks` implementation, which does nothing but delegate to the configured resolver. Implement `JokenJwks.Resolver` yourself to replace the resolution strategy entirely.

The library never performs network I/O itself. `:fetch` is yours, which means the HTTP client, timeouts, proxies, and TLS configuration are yours too.

Cache lookups go directly to an ETS table, with no message to the cache process on the happy path. Only a lookup miss goes through the cache process, where it either joins a refresh already in flight — or starts one if allowed by a cooldown timer. So a burst of requests carrying a JWT with an unknown `kid` does not cause a fetch per request.

## Refresh and cache behaviour

The initial fetch happens asynchronously at startup, so a slow or unreachable provider cannot block your supervision tree from starting. From then on the key set is refreshed periodically.

`JokenJwks.Cache` options:

| option | default | meaning |
| --- | --- | --- |
| `:name` | required | names the source; the resolver's `:source` option refers to it |
| `:fetch` | required | arity-zero function returning `{:ok, jwks_json}` or `{:error, reason}` |
| `:refresh_interval` | 1 hour | interval between periodic refreshes |
| `:failure_retry_interval` | 10 seconds | backoff base after a failed refresh; must not exceed `:refresh_interval` |
| `:max_age` | 24 hours | how long before a fetched key set is discarded |
| `:unknown_kid_cooldown` | 5 minutes | minimum interval between refreshes triggered by an unknown kid |

A source reports one of four states through `JokenJwks.Cache.status/1`:

- `:loading` — no current key set, a refresh is in flight
- `:ready` — a current key set exists and the latest refresh succeeded
- `:degraded` — a current key set exists but the latest refresh failed; keys are still served
- `:unready` — no current key set, the latest attempt failed, a retry is scheduled

`ready?/1`  returns true for the states that can serve lookups. The intent is that you use this function as part of a healthcheck endpoint in your backend.

Two `:telemetry` events are emitted:

- `[:joken_jwks, :refresh]` — `%{source:, reason:, outcome:}`
- `[:joken_jwks, :status, :transition]` — `%{source:, from:, to:}`

## Interpretation of the JWKS RFC

The JWKS specification (RFC 7517) defines several optional members and SHOULD-level recommendations that providers implement differently. For example, Google includes the "alg" member on every JWK, while Microsoft may omit it. This library applies the following rules when selecting a JWK:

- A JWK must have a "kid", even if the JWKS contains only a single key.
- Keys whose "use" member is present and not "sig" are ignored.
- Keys whose "key_ops" member is present but does not include "verify" are ignored.
- Symmetric keys ("kty": "oct") and keys whose cryptographic material cannot be parsed are ignored.
- The "alg" member is optional. When present, it must match the JWT protected header's "alg". When absent, the key is considered compatible with any algorithm.
- Exactly one JWK must match the token's "kid" and "alg". Multiple matches are treated as an error rather than choosing one arbitrarily.

That's it for now :)

## Copyright and License

Copyright (c) 2018 Victor Nascimento

Copyright (c) 2026 Nomasystems S.L.U. (Version 2)
 
Licensed under the Apache License, Version 2.0. See `LICENSE`.
