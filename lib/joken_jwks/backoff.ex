defmodule JokenJwks.Backoff do
  @moduledoc """
  Capped exponential backoff with full jitter.
  """

  @type interval_ms :: pos_integer()
  @type delay_ms :: non_neg_integer()

  @enforce_keys [:base_interval, :maximum_interval, :current_cap]
  defstruct [:base_interval, :maximum_interval, :current_cap]

  @opaque t :: %__MODULE__{
            base_interval: interval_ms(),
            maximum_interval: interval_ms(),
            current_cap: interval_ms()
          }

  @spec new(
          base_interval :: interval_ms(),
          maximum_interval :: interval_ms()
        ) :: t()
  def new(base_interval, maximum_interval)
      when is_integer(base_interval) and base_interval > 0 and
             is_integer(maximum_interval) and maximum_interval > 0 and
             base_interval <= maximum_interval do
    %__MODULE__{
      base_interval: base_interval,
      maximum_interval: maximum_interval,
      current_cap: base_interval
    }
  end

  @spec reset(t()) :: t()
  def reset(%__MODULE__{} = backoff) do
    %{backoff | current_cap: backoff.base_interval}
  end

  @spec next_delay(t()) :: {delay_ms(), t()}
  def next_delay(%__MODULE__{} = backoff) do
    delay = Enum.random(0..backoff.current_cap)

    next_backoff = %{
      backoff
      | current_cap: min(backoff.current_cap * 2, backoff.maximum_interval)
    }

    {delay, next_backoff}
  end
end
