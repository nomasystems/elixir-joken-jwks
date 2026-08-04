defmodule JokenJwks.CacheTest do
  use ExUnit.Case, async: true

  alias JokenJwks.Cache
  alias JokenJwks.Cache.Table
  alias JokenJwks.TestKeys
  alias JokenJwks.Timer

  def handle_telemetry(event, measurements, metadata, destination) do
    send(destination, {:telemetry, event, measurements, metadata})
  end

  test "child_spec returns a valid supervisor child spec" do
    source = :cache_test_source

    options = [
      name: source,
      fetch: fn -> {:error, :offline} end,
      refresh_interval: 1,
      failure_retry_interval: 1,
      max_age: 2,
      unknown_kid_cooldown: 3
    ]

    assert %{
             id: {Cache, ^source},
             start: {Cache, :start_link, [^options]}
           } = Supervisor.child_spec({Cache, options}, [])
  end

  test "child_spec validates options" do
    source = :cache_test_source

    assert_raise ArgumentError, fn ->
      Cache.child_spec(name: source, fetch: fn _request -> {:error, :offline} end)
    end

    assert_raise ArgumentError, fn ->
      Cache.child_spec(
        name: source,
        fetch: fn -> {:error, :offline} end,
        unsupported_option: false
      )
    end

    assert_raise ArgumentError, fn ->
      Cache.child_spec(
        name: source,
        fetch: fn -> {:error, :offline} end,
        refresh_interval: 1,
        failure_retry_interval: 2
      )
    end
  end

  test "performs initial fetch asynchronously" do
    attach_telemetry([:joken_jwks, :status, :transition])

    test_process = self()

    fetch = fn ->
      send(test_process, {:fetch_started, self()})

      receive do
        :complete_fetch -> {:ok, jwk_set()}
      end
    end

    source = :cache_test_source
    start_supervised!({Cache, name: source, fetch: fetch})

    assert_receive {:telemetry, [:joken_jwks, :status, :transition], %{},
                    %{
                      source: ^source,
                      from: :unready,
                      to: :loading
                    }}

    assert Cache.status(source) == :loading
    refute Cache.ready?(source)

    assert_receive {:fetch_started, fetch_process}
    send(fetch_process, :complete_fetch)

    assert_receive {:telemetry, [:joken_jwks, :status, :transition], %{},
                    %{
                      source: ^source,
                      from: :loading,
                      to: :ready
                    }}

    assert Cache.status(source) == :ready
    assert Cache.ready?(source)
  end

  test "concurrent lookups wait on in-flight refresh" do
    source = :cache_test_source
    test_process = self()
    rotated_kid = "rotated-key"
    rotated_jwk_set = jwk_set(rotated_kid)
    fetch_counter = start_supervised!({Agent, fn -> 0 end})

    fetch = fn ->
      fetch_number = Agent.get_and_update(fetch_counter, &{&1 + 1, &1 + 1})
      reference = make_ref()
      send(test_process, {:fetch_started, fetch_number, self(), reference})

      receive do
        {^reference, result} -> result
      end
    end

    start_supervised!({Cache, name: source, fetch: fetch})

    assert_receive {:fetch_started, 1, initial_fetch_pid, initial_fetch_reference}

    first_lookup =
      Task.async(fn ->
        send(test_process, :first_lookup_started)
        Cache.lookup(source, rotated_kid)
      end)

    second_lookup =
      Task.async(fn ->
        send(test_process, :second_lookup_started)
        Cache.lookup(source, rotated_kid)
      end)

    assert_receive :first_lookup_started
    assert_receive :second_lookup_started
    assert Cache.status(source) == :loading
    send(initial_fetch_pid, {initial_fetch_reference, {:ok, rotated_jwk_set}})

    for lookup <- [first_lookup, second_lookup] do
      assert {:ok, [%{kid: ^rotated_kid}]} = Task.await(lookup)
    end

    assert Agent.get(fetch_counter, & &1) == 1
  end

  test "on initial fetch failure a retry is scheduled" do
    source = :cache_test_source
    {fetch, _response_queue} = fetch_with_responses([{:error, :offline}, {:error, :offline}])
    timer = start_supervised!({Timer.Fake, []})
    attach_telemetry([:joken_jwks, :status, :transition])

    start_supervised!(
      {Cache,
       name: source,
       fetch: fetch,
       timer: Timer.Fake.new(timer),
       refresh_interval: 100,
       failure_retry_interval: 20}
    )

    assert_receive {:telemetry, [:joken_jwks, :status, :transition], %{},
                    %{
                      source: ^source,
                      from: :unready,
                      to: :loading
                    }}

    assert_receive {:telemetry, [:joken_jwks, :status, :transition], %{},
                    %{
                      source: ^source,
                      from: :loading,
                      to: :unready
                    }}

    retry_timer = scheduled_timer(timer, :retry)
    assert Timer.Fake.fire(timer, retry_timer.reference) == :ok

    assert_receive {:telemetry, [:joken_jwks, :status, :transition], %{},
                    %{
                      source: ^source,
                      from: :unready,
                      to: :loading
                    }}

    assert_receive {:telemetry, [:joken_jwks, :status, :transition], %{},
                    %{
                      source: ^source,
                      from: :loading,
                      to: :unready
                    }}
  end

  test "lookup of an unavailable source" do
    assert Cache.lookup(:cache_test_source, "key-1") == :unready
  end

  test "an unknown-kid lookup refreshes the key set before returning" do
    source = :cache_test_source

    {fetch, _response_queue} =
      fetch_with_responses([{:ok, jwk_set("initial-key")}, {:ok, jwk_set("rotated-key")}])

    timer = start_supervised!({Timer.Fake, []})

    start_supervised!({Cache, name: source, fetch: fetch, timer: Timer.Fake.new(timer)})

    assert {:ok, [_ | _]} = Cache.lookup(source, "initial-key")
    assert Timer.Fake.fire(timer, scheduled_timer(timer, :cooldown).reference) == :ok
    assert Cache.status(source) == :ready

    assert {:ok, [%{kid: "rotated-key"}]} = Cache.lookup(source, "rotated-key")
    assert Table.lookup(source, "initial-key") == :not_found
  end

  test "refresh cooldown" do
    source = :cache_test_source
    current_jwk_set = jwk_set("current-key")
    fetch_counter = start_supervised!({Agent, fn -> 0 end})

    fetch = fn ->
      Agent.update(fetch_counter, &(&1 + 1))
      {:ok, current_jwk_set}
    end

    timer = start_supervised!({Timer.Fake, []})

    start_supervised!({Cache, name: source, fetch: fetch, timer: Timer.Fake.new(timer)})

    assert {:ok, [_ | _]} = Cache.lookup(source, "current-key")
    assert Cache.lookup(source, "unknown-key") == :miss
    assert Cache.lookup(source, "unknown-key") == :miss
    assert Agent.get(fetch_counter, & &1) == 1

    attach_telemetry([:joken_jwks, :refresh])

    assert Timer.Fake.fire(timer, scheduled_timer(timer, :cooldown).reference) == :ok
    assert Cache.lookup(source, "unknown-key") == :miss
    assert Agent.get(fetch_counter, & &1) == 2

    assert_receive {:telemetry, [:joken_jwks, :refresh], %{},
                    %{
                      source: ^source,
                      reason: :unknown_kid,
                      outcome: :success
                    }}
  end

  test "manual refresh" do
    source = :cache_test_source
    attach_telemetry([:joken_jwks, :status, :transition])

    {fetch, _response_queue} =
      fetch_with_responses([{:ok, jwk_set("first-key")}, {:ok, jwk_set("second-key")}])

    start_supervised!({Cache, name: source, fetch: fetch})

    assert_receive {:telemetry, [:joken_jwks, :status, :transition], %{},
                    %{
                      source: ^source,
                      from: :loading,
                      to: :ready
                    }}

    assert {:ok, _} = Table.lookup(source, "first-key")
    assert Cache.refresh(source) == :ok

    assert Table.lookup(source, "first-key") == :not_found
    assert {:ok, _} = Table.lookup(source, "second-key")
  end

  test "a successful fetch of an empty key set is not treated as a fetch failure" do
    source = :cache_test_source
    {fetch, _response_queue} = fetch_with_responses([{:ok, jwk_set()}, {:ok, %{"keys" => []}}])
    timer = start_supervised!({Timer.Fake, []})

    start_supervised!({Cache, name: source, fetch: fetch, timer: Timer.Fake.new(timer)})

    assert {:ok, [_ | _]} = Cache.lookup(source, "key-1")
    assert Cache.refresh(source) == :ok

    assert Cache.lookup(source, "key-1") == :miss
    assert Cache.status(source) == :ready
  end

  test "failed refresh" do
    source = :cache_test_source
    {fetch, _response_queue} = fetch_with_responses([{:ok, jwk_set()}, {:error, :offline}])
    timer = start_supervised!({Timer.Fake, []})

    start_supervised!({Cache, name: source, fetch: fetch, timer: Timer.Fake.new(timer)})

    assert {:ok, original_candidates} = Cache.lookup(source, "key-1")
    expiry_timer_ref_before_refresh = scheduled_timer(timer, :expiry).reference

    assert Cache.refresh(source) == {:error, :refresh_failed}

    assert Cache.lookup(source, "key-1") == {:ok, original_candidates}
    assert Cache.status(source) == :degraded
    assert Cache.ready?(source)
    refute is_nil(scheduled_timer(timer, :periodic))
    expiry_timer_ref_after_refresh = scheduled_timer(timer, :expiry).reference
    assert expiry_timer_ref_after_refresh == expiry_timer_ref_before_refresh
  end

  test "a periodic timer refreshes the key set and resets the expiry timer" do
    source = :cache_test_source

    {fetch, _response_queue} =
      fetch_with_responses([
        {:ok, jwk_set("initial-periodic-key")},
        {:ok, jwk_set("refreshed-periodic-key")}
      ])

    timer = start_supervised!({Timer.Fake, []})

    start_supervised!({Cache, name: source, fetch: fetch, timer: Timer.Fake.new(timer)})

    assert {:ok, [_ | _]} = Cache.lookup(source, "initial-periodic-key")
    attach_telemetry([:joken_jwks, :refresh])

    expiry_timer_ref_before_refresh = scheduled_timer(timer, :expiry).reference
    periodic_timer = scheduled_timer(timer, :periodic)
    assert Timer.Fake.fire(timer, periodic_timer.reference) == :ok

    assert_receive {:telemetry, [:joken_jwks, :refresh], %{},
                    %{
                      source: ^source,
                      reason: :periodic,
                      outcome: :success
                    }}

    assert {:ok, [%{kid: "refreshed-periodic-key"}]} =
             Cache.lookup(source, "refreshed-periodic-key")

    expiry_timer_ref_after_refresh = scheduled_timer(timer, :expiry).reference
    refute expiry_timer_ref_after_refresh == expiry_timer_ref_before_refresh
  end

  test "expiry clears the key set and initiates a refresh" do
    source = :cache_test_source
    {fetch, _response_queue} = fetch_with_responses([{:ok, jwk_set()}, {:error, :offline}])
    timer = start_supervised!({Timer.Fake, []})

    start_supervised!({Cache, name: source, fetch: fetch, timer: Timer.Fake.new(timer)})

    assert {:ok, [_ | _]} = Cache.lookup(source, "key-1")
    attach_telemetry([:joken_jwks, :status, :transition])

    expiry_timer = scheduled_timer(timer, :expiry)
    assert Timer.Fake.fire(timer, expiry_timer.reference) == :ok

    assert_receive {:telemetry, [:joken_jwks, :status, :transition], %{},
                    %{
                      source: ^source,
                      from: :ready,
                      to: :loading
                    }}

    assert_receive {:telemetry, [:joken_jwks, :status, :transition], %{},
                    %{
                      source: ^source,
                      from: :loading,
                      to: :unready
                    }}

    assert Table.lookup(source, "key-1") == :not_found
  end

  defp jwk_set(kid \\ "key-1") do
    %{"keys" => [TestKeys.signing_jwk_map(%{"kid" => kid})]}
  end

  defp fetch_with_responses(responses) do
    response_queue = start_supervised!({Agent, fn -> responses end})

    fetch = fn ->
      Agent.get_and_update(response_queue, fn [response | remaining] -> {response, remaining} end)
    end

    {fetch, response_queue}
  end

  defp scheduled_timer(timer, kind) do
    Enum.find(Timer.Fake.scheduled(timer), fn
      %{message: {:joken_jwks_cache_timer, ^kind, _token}} -> true
      _ -> false
    end)
  end

  defp attach_telemetry(event) do
    test_process = self()
    telemetry_handler = {__MODULE__, test_process, make_ref()}

    :ok =
      :telemetry.attach(
        telemetry_handler,
        event,
        &__MODULE__.handle_telemetry/4,
        test_process
      )

    on_exit(fn -> :telemetry.detach(telemetry_handler) end)
  end
end
