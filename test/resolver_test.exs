defmodule JokenJwks.ResolverTest do
  use ExUnit.Case, async: true

  alias JokenJwks.{JWKSetResolver, TestKeys}

  test "resolve success" do
    jwk = TestKeys.signing_jwk_map()

    start_supervised!(
      {JokenJwks.Cache, name: :source, fetch: fn -> {:ok, %{"keys" => [jwk]}} end}
    )

    assert {:ok, %Joken.Signer{alg: "RS256"}} =
             JWKSetResolver.resolve_signer(
               %{"alg" => "RS256", "kid" => "key-1"},
               source: :source,
               allowed_algs: nil
             )

    assert {:ok, %Joken.Signer{alg: "RS256"}} =
             JWKSetResolver.resolve_signer(
               %{"alg" => "RS256", "kid" => "key-1"},
               source: :source,
               allowed_algs: ["RS256"]
             )
  end

  test "requires jwt header members kid and alg" do
    invalid_headers = [
      nil,
      %{},
      %{"alg" => "RS256"},
      %{"kid" => "key-1"},
      %{"alg" => nil, "kid" => "key-1"},
      %{"alg" => "RS256", "kid" => 1}
    ]

    for protected_header <- invalid_headers do
      assert JWKSetResolver.resolve_signer(protected_header, source: :primary_oidc) ==
               {:error, :invalid_protected_header}
    end
  end

  test "rejects an algorithm outside the configured policy" do
    assert JWKSetResolver.resolve_signer(
             %{"alg" => "RS256", "kid" => "key-1"},
             source: :source,
             allowed_algs: ["ES256"]
           ) == {:error, :algorithm_not_allowed}
  end

  test "an unavailable source" do
    assert JWKSetResolver.resolve_signer(
             %{"alg" => "RS256", "kid" => "key-1"},
             source: :unavailable_source
           ) == {:error, :jwks_not_ready}
  end

  test "no matching signing key" do
    start_supervised!({JokenJwks.Cache, name: :source, fetch: fn -> {:ok, %{"keys" => []}} end})

    assert JWKSetResolver.resolve_signer(
             %{"alg" => "RS256", "kid" => "key-1"},
             source: :source
           ) == {:error, :no_matching_signing_key}
  end

  test "multiple matching signing keys" do
    jwk = TestKeys.signing_jwk_map()

    start_supervised!(
      {JokenJwks.Cache, name: :source, fetch: fn -> {:ok, %{"keys" => [jwk, jwk]}} end}
    )

    assert JWKSetResolver.resolve_signer(
             %{"alg" => "RS256", "kid" => "key-1"},
             source: :source
           ) == {:error, :multiple_matching_signing_keys}
  end

  test "jwk header indicated alg incompatible with the signing key" do
    # An alg-less candidate matches any protected-header alg, so candidate selection
    # succeeds but signer creation will reject the RSA key.
    jwk = TestKeys.signing_jwk_map() |> Map.delete("alg")

    start_supervised!(
      {JokenJwks.Cache, name: :source, fetch: fn -> {:ok, %{"keys" => [jwk]}} end}
    )

    assert JWKSetResolver.resolve_signer(
             %{"alg" => "HS256", "kid" => "key-1"},
             source: :source
           ) == {:error, :incompatible_signing_key}
  end
end
