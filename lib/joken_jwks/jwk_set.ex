defmodule JokenJwks.JWKSet do
  @moduledoc """
  Parse a JSON-decoded JWK Set.

  This parses only keys relevant for signature verification, rather than
  being a full RFC 7517-compliant parser.
  """

  @type parse_error :: :invalid_jwks_document

  @doc "Converts a decoded JWK Set document into cache candidates."
  @spec parse(JokenJwks.JSON.value()) ::
          {:ok, [JokenJwks.Candidate.t()]}
          | {:error, parse_error()}
  def parse(%{"keys" => keys}) when is_list(keys) do
    if Enum.all?(keys, &is_map/1) do
      candidates =
        keys
        |> Enum.reduce([], &reduce_candidate/2)
        |> Enum.reverse()

      {:ok, candidates}
    else
      {:error, :invalid_jwks_document}
    end
  end

  def parse(_value), do: {:error, :invalid_jwks_document}

  defp reduce_candidate(key, candidates) do
    case parse_candidate(key) do
      {:ok, candidate} -> [candidate | candidates]
      :skip -> candidates
    end
  end

  defp parse_candidate(%{"kid" => kid} = jwk_map) when is_binary(kid) do
    with true <- signing_use?(jwk_map),
         true <- key_ops_has_verify?(jwk_map),
         true <- asymmetric_key_type?(jwk_map),
         {:ok, alg} <- optional_string(jwk_map, "alg"),
         {:ok, jwk} <- jwk(jwk_map) do
      {:ok, %JokenJwks.Candidate{kid: kid, alg: alg, jwk: jwk}}
    else
      _ -> :skip
    end
  end

  defp parse_candidate(_key), do: :skip

  defp signing_use?(key) do
    case Map.fetch(key, "use") do
      :error -> true
      {:ok, "sig"} -> true
      {:ok, _} -> false
    end
  end

  defp key_ops_has_verify?(key) do
    case Map.fetch(key, "key_ops") do
      :error ->
        true

      {:ok, key_ops} when is_list(key_ops) ->
        "verify" in key_ops

      {:ok, _} ->
        false
    end
  end

  defp asymmetric_key_type?(%{"kty" => "oct"}), do: false
  defp asymmetric_key_type?(_key), do: true

  defp optional_string(key, member) do
    case Map.fetch(key, member) do
      :error -> {:ok, nil}
      {:ok, value} when is_binary(value) -> {:ok, value}
      {:ok, _} -> :error
    end
  end

  defp jwk(jwk_map) do
    case JOSE.JWK.from_map(jwk_map) do
      %JOSE.JWK{} = jwk ->
        {:ok, jwk}

      _invalid ->
        :error
    end
  rescue
    _exception -> :error
  catch
    _kind, _reason -> :error
  end
end
