defmodule JokenJwks.Timer.SystemTest do
  use ExUnit.Case, async: true

  alias JokenJwks.Timer
  alias JokenJwks.Timer.System, as: SystemTimer

  test "the system timer delivers scheduled messages" do
    timer = SystemTimer.new()

    timer_ref = Timer.send_after(timer, self(), :delivered, 0)

    assert is_reference(timer_ref)
    assert_receive :delivered
  end

  test "the system timer cancels pending messages" do
    timer = SystemTimer.new()
    timer_ref = Timer.send_after(timer, self(), :cancelled, :timer.minutes(1))

    assert Timer.cancel(timer, timer_ref) == :ok
    refute_receive :cancelled, 0
  end
end
