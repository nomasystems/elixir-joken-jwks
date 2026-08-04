defmodule JokenJwks.JSON do
  @moduledoc false

  @type scalar :: nil | boolean() | number() | String.t()

  @typedoc """
  A JSON-compatible value.
  """
  @type value ::
          scalar()
          | [value()]
          | %{optional(String.t()) => value()}
end
