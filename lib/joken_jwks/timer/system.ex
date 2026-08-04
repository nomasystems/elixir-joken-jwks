defmodule JokenJwks.Timer.System do
  @moduledoc """
  A `JokenJwks.Timer` backed by `Process` timers.
  """

  @behaviour JokenJwks.Timer

  @spec new() :: JokenJwks.Timer.t()
  def new, do: {__MODULE__, nil}

  @impl true
  def send_after(_context, destination, message, delay) do
    Process.send_after(destination, message, delay)
  end

  @impl true
  def cancel(_context, timer_ref) do
    _remaining_time = Process.cancel_timer(timer_ref)
    :ok
  end
end
