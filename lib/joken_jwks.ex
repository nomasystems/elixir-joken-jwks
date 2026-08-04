defmodule JokenJwks do
  @moduledoc """
  A Joken verification hook that resolves a signer from a protected JWT header.
  The hook is configured with a resolver module and resolver-specific options.
  The resolver-returned signer always replaces the signer supplied to the
  hook. Resolver failures halt verification.
  """

  use Joken.Hooks

  @type resolver_config :: {module(), keyword()}

  @impl true
  @spec before_verify(Joken.Hooks.hook_options(), Joken.Hooks.verify_input()) ::
          {:cont, Joken.Hooks.verify_input()} | Joken.Hooks.halt_tuple()
  def before_verify(hook_options, {token, _signer}) do
    {resolver, resolver_options} = resolver_config!(hook_options)

    with {:ok, protected_header} <- Joken.peek_header(token),
         {:ok, resolved_signer} <-
           resolver.resolve_signer(protected_header, resolver_options) do
      {:cont, {token, resolved_signer}}
    else
      {:error, _reason} = error -> {:halt, error}
    end
  end

  defp resolver_config!(hook_options) do
    case Keyword.fetch!(hook_options, :resolver) do
      {resolver, resolver_options}
      when is_atom(resolver) and is_list(resolver_options) ->
        if Keyword.keyword?(resolver_options) do
          {resolver, resolver_options}
        else
          raise ArgumentError, "resolver options must be a keyword list"
        end

      other ->
        raise ArgumentError,
              "expected :resolver to be a {module, keyword} tuple, got: #{inspect(other)}"
    end
  end
end
