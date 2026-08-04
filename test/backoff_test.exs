defmodule JokenJwks.BackoffTest do
  use ExUnit.Case, async: true

  alias JokenJwks.Backoff

  test "returns jittered delays within the exponential cap" do
    initial = Backoff.new(10, 25)

    {first_delay, next_backoff} = Backoff.next_delay(initial)
    {second_delay, next_backoff} = Backoff.next_delay(next_backoff)
    {third_delay, next_backoff} = Backoff.next_delay(next_backoff)

    assert first_delay in 0..10
    assert second_delay in 0..20
    assert third_delay in 0..25
    assert Backoff.reset(next_backoff) == initial
  end
end
