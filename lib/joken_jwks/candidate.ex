defmodule JokenJwks.Candidate do
  @moduledoc """
  A candidate retained in a JWK Set cache.

  A parsed `JOSE.JWK` is retained together with the RFC 7517 metadata
  that affects key selection based on a JWT protected-header.
  """

  @enforce_keys [:kid, :jwk]
  defstruct [:kid, :alg, :jwk]

  @type t :: %__MODULE__{
          kid: String.t(),
          alg: String.t() | nil,
          jwk: JOSE.JWK.t()
        }
end
