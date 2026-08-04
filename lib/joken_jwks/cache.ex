defmodule JokenJwks.Cache do
  @moduledoc """
  A named JWK Set cache source.
  """

  use GenServer

  alias JokenJwks.{Backoff, JWKSet, Timer}
  alias JokenJwks.Cache.{State, Table}
  alias JokenJwks.Cache.State.{Refresh, Scheduled}

  @option_interval_defaults [
    refresh_interval: :timer.hours(1),
    failure_retry_interval: :timer.seconds(10),
    max_age: :timer.hours(24),
    unknown_kid_cooldown: :timer.minutes(5)
  ]

  @option_defaults [timer: JokenJwks.Timer.System.new()] ++ @option_interval_defaults

  @timer_message_tag :joken_jwks_cache_timer

  @type source :: atom()
  @type interval_ms :: pos_integer()

  @typedoc """
  The readiness state of a cache source.

  - `:loading` means no current key set exists and a refresh is in flight.
  - `:ready` means a current key set exists and the latest refresh succeeded.
  - `:degraded` means a current key set exists but the latest refresh failed.
  - `:unready` means no current key set exists, the latest refresh attempt failed,
    and a retry is scheduled using backoff.
  """
  @type status :: :loading | :ready | :degraded | :unready

  @type fetch_result ::
          {:ok, JokenJwks.JSON.value()}
          | {:error, term()}
  @type fetch_fun :: (-> fetch_result())

  @type option ::
          {:name, source()}
          | {:fetch, fetch_fun()}
          | {:refresh_interval, interval_ms()}
          | {:failure_retry_interval, interval_ms()}
          | {:max_age, interval_ms()}
          | {:unknown_kid_cooldown, interval_ms()}
          | {:timer, Timer.t()}
  @type options :: [option()]

  @doc "Starts a cache source."
  @spec start_link(options()) :: GenServer.on_start()
  def start_link(options) do
    config = validate_options!(options)
    GenServer.start_link(__MODULE__, config, name: config.name)
  end

  @doc false
  @spec child_spec(options()) :: Supervisor.child_spec()
  def child_spec(options) do
    %{name: name} = validate_options!(options)

    %{
      id: {__MODULE__, name},
      start: {__MODULE__, :start_link, [options]},
      type: :worker,
      restart: :permanent,
      shutdown: 5_000
    }
  end

  @doc "Returns the current readiness state."
  @spec status(source()) :: status()
  def status(source), do: call(source, :status, :unready)

  @doc "Returns whether the readiness state allows for key lookups."
  @spec ready?(source()) :: boolean()
  def ready?(source), do: status(source) in [:ready, :degraded]

  @doc """
  Resolves candidates for a given `kid`.
  """
  @spec lookup(source(), kid :: String.t()) ::
          {:ok, nonempty_list(JokenJwks.Candidate.t())}
          | :miss
          | :unready
  def lookup(source, kid) do
    # We hit the table directly from outside the cache process,
    # Only misses need to be resolved via the process.
    case Table.lookup(source, kid) do
      {:ok, candidates} ->
        {:ok, candidates}

      :not_found ->
        resolve_lookup_miss(source, kid)

      :table_unavailable ->
        resolve_lookup_miss(source, kid)
    end
  end

  @doc """
  Starts a manual refresh, or waits for an in-flight refresh to complete.
  """
  @spec refresh(source()) :: :ok | {:error, :refresh_failed}
  def refresh(source), do: call(source, :refresh, {:error, :refresh_failed})

  @impl true
  def init(config) do
    Table.new(config.name)

    state = %State{
      name: config.name,
      fetch: config.fetch,
      timer: config.timer,
      refresh_interval: config.refresh_interval,
      failure_retry_interval: config.failure_retry_interval,
      max_age: config.max_age,
      unknown_kid_cooldown: config.unknown_kid_cooldown,
      retry_state: Backoff.new(config.failure_retry_interval, config.refresh_interval)
    }

    {:ok, state, {:continue, :initial_refresh}}
  end

  @impl true
  def handle_continue(:initial_refresh, state) do
    {:noreply, start_refresh(state, :initial)}
  end

  @impl true
  def handle_call(:status, _from, state) do
    {:reply, status_of(state), state}
  end

  def handle_call(:resolve_lookup_miss, from, %State{refresh: %Refresh{}} = state) do
    {:noreply, add_waiter(state, {:lookup, from})}
  end

  def handle_call(:resolve_lookup_miss, _from, %State{cooldown_timer: %Scheduled{}} = state) do
    {:reply, key_set_result(state), state}
  end

  def handle_call(
        :resolve_lookup_miss,
        _from,
        %State{key_set_state: :absent, next_refresh: {:retry, %Scheduled{}}} = state
      ) do
    {:reply, :unready, state}
  end

  def handle_call(:resolve_lookup_miss, from, state) do
    {:noreply, start_refresh(state, :unknown_kid, {:lookup, from})}
  end

  def handle_call(:refresh, from, %State{refresh: %Refresh{}} = state) do
    {:noreply, add_waiter(state, {:refresh, from})}
  end

  def handle_call(:refresh, from, state) do
    {:noreply, start_refresh(state, :manual, {:refresh, from})}
  end

  @impl true
  def handle_info(
        {task_reference, {:ok, candidates}},
        %State{refresh: %Refresh{task: %Task{ref: task_reference}}} = state
      ) do
    Process.demonitor(task_reference, [:flush])
    {:noreply, complete_refresh(state, candidates)}
  end

  def handle_info(
        {task_reference, {:error, :refresh_failed}},
        %State{refresh: %Refresh{task: %Task{ref: task_reference}}} = state
      ) do
    Process.demonitor(task_reference, [:flush])
    {:noreply, fail_refresh(state)}
  end

  def handle_info(
        {:DOWN, task_reference, :process, _pid, _reason},
        %State{refresh: %Refresh{task: %Task{ref: task_reference}}} = state
      ) do
    {:noreply, fail_refresh(state)}
  end

  def handle_info(
        {@timer_message_tag, kind, token},
        %State{next_refresh: {kind, %Scheduled{token: token}}} = state
      )
      when kind in [:periodic, :retry] do
    state = %{state | next_refresh: nil}
    {:noreply, start_refresh(state, kind)}
  end

  def handle_info(
        {@timer_message_tag, :expiry, token},
        %State{expiry_timer: %Scheduled{token: token}} = state
      ) do
    {:noreply, expire_key_set(state)}
  end

  def handle_info(
        {@timer_message_tag, :cooldown, token},
        %State{cooldown_timer: %Scheduled{token: token}} = state
      ) do
    {:noreply, %{state | cooldown_timer: nil}}
  end

  def handle_info({@timer_message_tag, _kind, _token}, state), do: {:noreply, state}

  def handle_info({task_reference, _result}, state) when is_reference(task_reference),
    do: {:noreply, state}

  def handle_info({:DOWN, _reference, :process, _pid, _reason}, state), do: {:noreply, state}

  defp resolve_lookup_miss(source, kid) do
    case call(source, :resolve_lookup_miss, :unready) do
      :current -> lookup_after_refresh(source, kid)
      :unready -> :unready
    end
  end

  defp lookup_after_refresh(source, kid) do
    case Table.lookup(source, kid) do
      {:ok, candidates} -> {:ok, candidates}
      :not_found -> :miss
      :table_unavailable -> :unready
    end
  end

  defp call(source, message, fallback) do
    GenServer.call(source, message, :infinity)
  catch
    :exit, _reason -> fallback
  end

  defp start_refresh(state, reason, waiter \\ nil, transition_from \\ nil) do
    previous_status = transition_from || status_of(state)
    state = cancel_next_refresh_timer(state)
    state = schedule_cooldown(state)

    task =
      Task.Supervisor.async_nolink(JokenJwks.RefreshTaskSupervisor, fn ->
        fetch_candidates(state.fetch)
      end)

    waiters = if waiter, do: [waiter], else: []
    state = %{state | refresh: %Refresh{task: task, reason: reason, waiters: waiters}}
    emit_status_transition_telemetry(state, previous_status)
  end

  defp add_waiter(%State{refresh: refresh} = state, waiter) do
    %{state | refresh: %{refresh | waiters: [waiter | refresh.waiters]}}
  end

  defp complete_refresh(%State{refresh: refresh} = state, candidates) do
    previous_status = status_of(state)
    :ok = Table.replace(state.name, candidates)

    state = cancel_expiry_timer(state)

    state = %{
      state
      | key_set_state: :current,
        refresh: nil,
        retry_state: Backoff.reset(state.retry_state)
    }

    state =
      state
      |> schedule_expiry()
      |> schedule_next_refresh(:periodic, state.refresh_interval)

    emit_refresh_telemetry(state.name, refresh.reason, :success)
    reply_waiters(refresh.waiters, :current, :ok)
    emit_status_transition_telemetry(state, previous_status)
  end

  defp fail_refresh(%State{refresh: refresh} = state) do
    previous_status = status_of(state)

    state =
      case state.key_set_state do
        :absent ->
          {delay, retry_state} = Backoff.next_delay(state.retry_state)

          state = %{state | refresh: nil, retry_state: retry_state}
          schedule_next_refresh(state, :retry, delay)

        _ ->
          state = %{state | key_set_state: :degraded, refresh: nil}
          schedule_next_refresh(state, :periodic, state.refresh_interval)
      end

    emit_refresh_telemetry(state.name, refresh.reason, :failure)
    reply_waiters(refresh.waiters, key_set_result(state), {:error, :refresh_failed})
    emit_status_transition_telemetry(state, previous_status)
  end

  defp expire_key_set(state) do
    previous_status = status_of(state)
    :ok = Table.clear(state.name)

    state = %{state | key_set_state: :absent, expiry_timer: nil}
    state = cancel_next_refresh_timer(state)

    if state.refresh do
      emit_status_transition_telemetry(state, previous_status)
    else
      start_refresh(state, :expired, nil, previous_status)
    end
  end

  defp fetch_candidates(fetch) do
    with {:ok, json_value} <- fetch.(),
         {:ok, candidates} <- JWKSet.parse(json_value) do
      {:ok, candidates}
    else
      _error -> {:error, :refresh_failed}
    end
  rescue
    _exception -> {:error, :refresh_failed}
  catch
    _kind, _reason -> {:error, :refresh_failed}
  end

  defp schedule_expiry(state) do
    scheduled = schedule_timer(state, :expiry, state.max_age)
    %{state | expiry_timer: scheduled}
  end

  defp schedule_cooldown(state) do
    state = cancel_cooldown_timer(state)
    scheduled = schedule_timer(state, :cooldown, state.unknown_kid_cooldown)
    %{state | cooldown_timer: scheduled}
  end

  defp schedule_next_refresh(state, kind, delay) when kind in [:periodic, :retry] do
    state = cancel_next_refresh_timer(state)
    scheduled = schedule_timer(state, kind, delay)
    %{state | next_refresh: {kind, scheduled}}
  end

  defp schedule_timer(state, kind, delay) do
    token = make_ref()
    reference = Timer.send_after(state.timer, self(), {@timer_message_tag, kind, token}, delay)
    %Scheduled{reference: reference, token: token}
  end

  defp cancel_expiry_timer(%State{expiry_timer: timer} = state) do
    cancel_timer(state, timer)
    %{state | expiry_timer: nil}
  end

  defp cancel_cooldown_timer(%State{cooldown_timer: timer} = state) do
    cancel_timer(state, timer)
    %{state | cooldown_timer: nil}
  end

  defp cancel_next_refresh_timer(%State{next_refresh: nil} = state), do: state

  defp cancel_next_refresh_timer(%State{next_refresh: {_kind, timer}} = state) do
    cancel_timer(state, timer)
    %{state | next_refresh: nil}
  end

  defp cancel_timer(_state, nil), do: :ok
  defp cancel_timer(state, timer), do: Timer.cancel(state.timer, timer.reference)

  defp reply_waiters(waiters, lookup_result, refresh_result) do
    Enum.each(waiters, fn
      {:lookup, from} -> GenServer.reply(from, lookup_result)
      {:refresh, from} -> GenServer.reply(from, refresh_result)
    end)
  end

  defp key_set_result(%State{key_set_state: :absent}), do: :unready
  defp key_set_result(%State{}), do: :current

  defp status_of(%State{key_set_state: :absent, refresh: %Refresh{}}), do: :loading
  defp status_of(%State{key_set_state: :absent}), do: :unready
  defp status_of(%State{key_set_state: :current}), do: :ready
  defp status_of(%State{key_set_state: :degraded}), do: :degraded

  defp emit_refresh_telemetry(source, reason, outcome) do
    :telemetry.execute(
      [:joken_jwks, :refresh],
      %{},
      %{source: source, reason: reason, outcome: outcome}
    )
  end

  defp emit_status_transition_telemetry(state, previous_status) do
    next_status = status_of(state)

    if previous_status != next_status do
      :telemetry.execute(
        [:joken_jwks, :status, :transition],
        %{},
        %{source: state.name, from: previous_status, to: next_status}
      )
    end

    state
  end

  defp validate_options!(options) when is_list(options) do
    options =
      Keyword.validate!(options, [:name, :fetch] ++ @option_defaults)

    name = Keyword.fetch!(options, :name)
    fetch = Keyword.fetch!(options, :fetch)

    unless is_atom(name) do
      raise ArgumentError, "cache :name must be an atom, got: #{inspect(name)}"
    end

    unless is_function(fetch, 0) do
      raise ArgumentError, "cache :fetch must be an arity-zero function"
    end

    case Keyword.fetch!(options, :timer) do
      {module, _context} when is_atom(module) -> :ok
      timer -> raise ArgumentError, "cache :timer must be a timer pair, got: #{inspect(timer)}"
    end

    Enum.each(@option_interval_defaults, fn {key, _default} ->
      value = Keyword.fetch!(options, key)

      unless is_integer(value) and value > 0 do
        raise ArgumentError,
              "cache #{inspect(key)} must be a positive integer in milliseconds, " <>
                "got: #{inspect(value)}"
      end
    end)

    config = Map.new(options)

    if config.failure_retry_interval > config.refresh_interval do
      raise ArgumentError,
            "cache :failure_retry_interval must be less than or equal to " <>
              ":refresh_interval"
    end

    config
  end
end
