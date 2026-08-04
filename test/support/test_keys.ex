defmodule JokenJwks.TestKeys do
  @moduledoc false

  @signing_metadata %{
    "kid" => "key-1",
    "use" => "sig",
    "key_ops" => ["verify"],
    "alg" => "RS256"
  }

  @spec private_jwk() :: JOSE.JWK.t()
  def private_jwk, do: JOSE.JWK.generate_key({:rsa, 1_024})

  @spec public_jwk() :: JOSE.JWK.t()
  def public_jwk, do: JOSE.JWK.to_public(private_jwk())

  @spec public_jwk_map(JOSE.JWK.t()) :: map()
  def public_jwk_map(private_jwk \\ private_jwk()) do
    {_metadata, public_jwk_map} = JOSE.JWK.to_public_map(private_jwk)
    public_jwk_map
  end

  @spec signing_jwk_map(map(), JOSE.JWK.t()) :: map()
  def signing_jwk_map(overrides \\ %{}, private_jwk \\ private_jwk()) do
    private_jwk
    |> public_jwk_map()
    |> Map.merge(@signing_metadata)
    |> Map.merge(overrides)
  end
end
