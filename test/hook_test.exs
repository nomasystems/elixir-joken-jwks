defmodule JokenJwks.HookTest do
  use ExUnit.Case, async: true

  alias JokenJwks.TestKeys

  defmodule FakeResolver do
    @behaviour JokenJwks.Resolver

    @impl true
    def resolve_signer(protected_header, options) when is_map(protected_header),
      do: options[:result]
  end

  defmodule TestToken do
    use Joken.Config

    add_hook(
      JokenJwks,
      resolver:
        {JokenJwks.JWKSetResolver, source: :hook_test_resolver_source, allowed_algs: ["RS256"]}
    )
  end

  test "before_verify replaces the incoming signer" do
    incoming_signer = Joken.Signer.create("HS256", "secret")
    resolved_signer = Joken.Signer.create("HS256", "another-secret")
    token = token_with_header(%{"alg" => "HS256", "kid" => "key-1", "custom" => true})

    options = [
      resolver: {FakeResolver, result: {:ok, resolved_signer}, source: :source}
    ]

    assert {:cont, {^token, ^resolved_signer}} =
             JokenJwks.before_verify(options, {token, incoming_signer})
  end

  test "before_verify halts on resolver failure" do
    incoming_signer = Joken.Signer.create("HS256", "secret")
    token = token_with_header(%{"alg" => "HS256", "kid" => "missing"})

    options = [
      resolver: {FakeResolver, result: {:error, :no_matching_signing_key}}
    ]

    assert {:halt, {:error, :no_matching_signing_key}} =
             JokenJwks.before_verify(options, {token, incoming_signer})
  end

  test "before_verify raises on missing resolver configuration" do
    signer = Joken.Signer.create("HS256", "incoming")
    token = token_with_header(%{"alg" => "HS256", "kid" => "key-1"})

    assert_raise KeyError, fn ->
      JokenJwks.before_verify([], {token, signer})
    end
  end

  test "end-to-end token verification" do
    kid = "my-key-id"
    private_jwk = TestKeys.private_jwk()
    fetched_jwk = TestKeys.signing_jwk_map(%{"kid" => kid}, private_jwk)

    fetch = fn ->
      {:ok, %{"keys" => [fetched_jwk]}}
    end

    start_supervised!({JokenJwks.Cache, name: :hook_test_resolver_source, fetch: fetch})

    token_signer = Joken.Signer.create("RS256", private_jwk, %{"kid" => kid})
    {:ok, token} = Joken.Signer.sign(%{}, token_signer)

    assert {:ok, %{}} = TestToken.verify(token)
  end

  defp token_with_header(extra_headers, secret \\ "token-secret") do
    signer = Joken.Signer.create("HS256", secret, extra_headers)
    {:ok, token} = Joken.Signer.sign(%{}, signer)
    token
  end
end
