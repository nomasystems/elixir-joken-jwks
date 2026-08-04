defmodule JokenJwks.JWKSetTest do
  use ExUnit.Case, async: true

  alias JokenJwks.{Candidate, JWKSet, TestKeys}

  test "parse of a key set with a single usable key" do
    assert {:ok,
            [
              %Candidate{
                kid: "key-1",
                alg: "RS256",
                jwk: _
              }
            ]} = JWKSet.parse(%{"keys" => [TestKeys.signing_jwk_map()], "unknown" => true})
  end

  test "parse retains only supported signature-verification jwks" do
    public_jwk = TestKeys.public_jwk_map()

    eligible = [
      Map.merge(public_jwk, %{"kid" => "no-metadata"}),
      Map.merge(public_jwk, %{"kid" => "use-sig", "use" => "sig"}),
      Map.merge(public_jwk, %{"kid" => "key-ops-verify", "key_ops" => ["verify"]}),
      Map.merge(public_jwk, %{
        "kid" => "use-sig-and-key-ops-verify",
        "use" => "sig",
        "key_ops" => ["sign", "verify"]
      })
    ]

    not_for_signature_verification = [
      Map.merge(public_jwk, %{"kid" => "use-enc", "use" => "enc"}),
      Map.merge(public_jwk, %{"kid" => "use-unknown", "use" => "private"}),
      Map.merge(public_jwk, %{"kid" => "key-ops-sign", "key_ops" => ["sign"]})
    ]

    unsupported = [
      Map.merge(public_jwk, %{"kid" => "symmetric", "kty" => "oct", "k" => "c2VjcmV0"}),
      Map.delete(public_jwk, "kid")
    ]

    malformed = [
      Map.merge(public_jwk, %{"kid" => nil}),
      Map.merge(public_jwk, %{"kid" => "invalid-key-ops", "key_ops" => "verify"}),
      Map.merge(public_jwk, %{"kid" => "invalid-alg", "alg" => nil}),
      %{"kid" => "invalid-rsa", "kty" => "RSA", "n" => 1, "e" => "AQAB"}
    ]

    jwk_maps =
      eligible ++
        not_for_signature_verification ++
        unsupported ++
        malformed

    assert {:ok, candidates} = JWKSet.parse(%{"keys" => jwk_maps})

    assert Enum.map(candidates, & &1.kid) == [
             "no-metadata",
             "use-sig",
             "key-ops-verify",
             "use-sig-and-key-ops-verify"
           ]
  end

  test "parse of an empty key set" do
    assert JWKSet.parse(%{"keys" => [], "unknown" => true}) == {:ok, []}
  end

  test "parse rejects malformed envelopes" do
    assert JWKSet.parse(nil) == {:error, :invalid_jwks_document}
    assert JWKSet.parse([]) == {:error, :invalid_jwks_document}
    assert JWKSet.parse(%{}) == {:error, :invalid_jwks_document}
    assert JWKSet.parse(%{"keys" => %{}}) == {:error, :invalid_jwks_document}
    assert JWKSet.parse(%{"keys" => [nil]}) == {:error, :invalid_jwks_document}
  end
end
