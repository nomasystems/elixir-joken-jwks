defmodule JokenJwks.Timer do
  @moduledoc """
  Schedules timers through an injectable implementation.
  This enables the use of a fake timer in tests.
  """

  @type context :: term()
  @type t :: {module(), context()}
  @type timer_ref :: reference()
  @type delay_ms :: non_neg_integer()

  @callback send_after(
              context(),
              destination :: pid(),
              message :: term(),
              delay_ms()
            ) :: timer_ref()

  @callback cancel(context(), timer_ref()) :: :ok

  @doc "Sends `msg` to `dest` after `time` milliseconds."
  @spec send_after(t(), pid(), term(), delay_ms()) :: timer_ref()
  def send_after({module, context}, dest, msg, delay) do
    module.send_after(context, dest, msg, delay)
  end

  @doc "Cancels a timer returned by `send_after/4`."
  @spec cancel(t(), timer_ref()) :: :ok
  def cancel({module, context}, timer_ref) do
    module.cancel(context, timer_ref)
  end
end
