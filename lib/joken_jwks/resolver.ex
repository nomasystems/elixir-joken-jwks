defmodule JokenJwks.Resolver do
  @moduledoc """
  Resolves a Joken signer from an unverified protected JWT header.
  """

  @typedoc """
  A signer-resolution failure.

  - `:invalid_protected_header` means the JWT header does not have the expected string `alg` and `kid` members.
  - `:algorithm_not_allowed` means the JWT header's alg value is not allowed by the resolver configuration.
  - `:no_matching_signing_key` means a current JWK Set exists but no candidate
    remains after filtering.
  - `:multiple_matching_signing_keys` means key selection remains ambiguous after filtering.
  - `:incompatible_signing_key` means the selected JWK and protected-header
    algorithm cannot be used together to construct a Joken signer.
  - `:jwks_not_ready` means no current JWK Set (even after attempting a refresh).
  """
  @type reason ::
          :invalid_protected_header
          | :algorithm_not_allowed
          | :no_matching_signing_key
          | :multiple_matching_signing_keys
          | :incompatible_signing_key
          | :jwks_not_ready

  @callback resolve_signer(Joken.claims(), keyword()) ::
              {:ok, Joken.Signer.t()}
              | {:error, reason()}
end
