defmodule JokenJwks.Timer.FakeTest do
  use ExUnit.Case, async: true

  alias JokenJwks.Timer

  test "fire explicitly fires a scheduled timer" do
    agent = start_supervised!({Timer.Fake, []})
    timer = Timer.Fake.new(agent)

    timer_ref = Timer.send_after(timer, self(), :test_message, 10_000)

    assert [
             %{
               reference: ^timer_ref,
               destination: destination,
               message: :test_message,
               delay: 10_000
             }
           ] = Timer.Fake.scheduled(agent)

    assert destination == self()
    refute_receive :test_message, 0

    assert Timer.Fake.fire(agent, timer_ref) == :ok
    assert_receive :test_message, 0
    assert Timer.Fake.fire(agent, timer_ref) == :not_found
  end

  test "cancel removes a scheduled timer" do
    agent = start_supervised!({Timer.Fake, []})
    timer = Timer.Fake.new(agent)
    timer_ref = Timer.send_after(timer, self(), :test_message, 123)

    assert Timer.cancel(timer, timer_ref) == :ok
    assert Timer.Fake.scheduled(agent) == []
    assert Timer.Fake.fire(agent, timer_ref) == :not_found
    refute_receive :test_message, 0
  end
end
