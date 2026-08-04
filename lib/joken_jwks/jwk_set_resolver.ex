defmodule JokenJwks.JWKSetResolver do
  @moduledoc """
  Resolves `Joken.Signer` instances from a RFC 7517 JWK Set via the cache.

  The resolver enforces the configured algorithm policy, retrieves candidates
  from a configured `JokenJwks.Cache` source, and requires exactly
  one matching candidate.

  To successfully resolve a signer, the JWS protected header must contain
  `alg` and `kid` parameters. A candidate JWK's `alg` parameter is optional;
  when present, it must match the protected-header `alg`.
  """

  @behaviour JokenJwks.Resolver

  @type option ::
          {:source, JokenJwks.Cache.source()}
          | {:allowed_algs, [String.t()]}
  @type options :: [option()]

  @impl true
  @spec resolve_signer(Joken.claims(), options()) ::
          {:ok, Joken.Signer.t()} | {:error, JokenJwks.Resolver.reason()}
  def resolve_signer(protected_header, options)

  def resolve_signer(%{"alg" => alg, "kid" => kid}, options)
      when is_binary(alg) and is_binary(kid) do
    options = validate_options!(options)

    with :ok <- ensure_algorithm_allowed(alg, options.allowed_algs),
         {:ok, candidates} <- lookup_candidates(options.source, kid),
         {:ok, candidate} <- select_candidate(candidates, kid, alg) do
      create_signer(alg, candidate.jwk)
    end
  end

  def resolve_signer(_protected_header, _options),
    do: {:error, :invalid_protected_header}

  defp ensure_algorithm_allowed(_alg, nil), do: :ok

  defp ensure_algorithm_allowed(alg, allowed_algs) do
    if alg in allowed_algs do
      :ok
    else
      {:error, :algorithm_not_allowed}
    end
  end

  defp lookup_candidates(source, kid) do
    case JokenJwks.Cache.lookup(source, kid) do
      {:ok, candidates} -> {:ok, candidates}
      :miss -> {:error, :no_matching_signing_key}
      :unready -> {:error, :jwks_not_ready}
    end
  end

  defp select_candidate(candidates, kid, alg) do
    candidates
    |> Enum.filter(&candidate_matches?(&1, kid, alg))
    |> require_exactly_one()
  end

  defp candidate_matches?(%JokenJwks.Candidate{} = candidate, kid, alg) do
    candidate.kid == kid and
      jwk_alg_allows?(candidate.alg, alg)
  end

  defp jwk_alg_allows?(nil, _header_alg), do: true
  defp jwk_alg_allows?(header_alg, header_alg), do: true
  defp jwk_alg_allows?(_jwk_alg, _header_alg), do: false

  defp require_exactly_one([]), do: {:error, :no_matching_signing_key}
  defp require_exactly_one([candidate]), do: {:ok, candidate}

  defp require_exactly_one([_candidate | _candidates]),
    do: {:error, :multiple_matching_signing_keys}

  defp create_signer(alg, jwk) do
    {:ok, Joken.Signer.create(alg, jwk)}
  rescue
    Joken.Error -> {:error, :incompatible_signing_key}
  end

  defp validate_options!(options) do
    options = Keyword.validate!(options, [:source, :allowed_algs])
    source = Keyword.fetch!(options, :source)
    allowed_algs = options[:allowed_algs]

    unless is_atom(source) do
      raise ArgumentError,
            "resolver :source must be an atom, got: #{inspect(source)}"
    end

    unless is_nil(allowed_algs) or is_list(allowed_algs) do
      raise ArgumentError,
            "resolver :allowed_algs must be a list, " <>
              "got: #{inspect(allowed_algs)}"
    end

    %{
      source: source,
      allowed_algs: allowed_algs
    }
  end
end
