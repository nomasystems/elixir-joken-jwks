defmodule JokenJwks.Cache.State do
  @moduledoc false

  alias JokenJwks.Backoff
  alias JokenJwks.Cache.State.{Refresh, Scheduled}

  @type key_set_state :: :absent | :current | :degraded

  @enforce_keys [
    :name,
    :fetch,
    :timer,
    :refresh_interval,
    :failure_retry_interval,
    :max_age,
    :unknown_kid_cooldown,
    :retry_state
  ]
  defstruct [
    :name,
    :fetch,
    :timer,
    :refresh_interval,
    :failure_retry_interval,
    :max_age,
    :unknown_kid_cooldown,
    :retry_state,
    :refresh,
    :next_refresh,
    :expiry_timer,
    :cooldown_timer,
    key_set_state: :absent
  ]

  @type t :: %__MODULE__{
          name: atom(),
          fetch: (-> {:ok, term()} | {:error, term()}),
          timer: JokenJwks.Timer.t(),
          refresh_interval: pos_integer(),
          failure_retry_interval: pos_integer(),
          max_age: pos_integer(),
          unknown_kid_cooldown: pos_integer(),
          retry_state: Backoff.t(),
          refresh: Refresh.t() | nil,
          next_refresh: {:periodic | :retry, Scheduled.t()} | nil,
          expiry_timer: Scheduled.t() | nil,
          cooldown_timer: Scheduled.t() | nil,
          key_set_state: key_set_state()
        }
end

defmodule JokenJwks.Cache.State.Refresh do
  @moduledoc false

  @type reason :: :initial | :periodic | :retry | :expired | :unknown_kid | :manual
  @type waiter :: {:lookup, GenServer.from()} | {:refresh, GenServer.from()}

  @enforce_keys [:task, :reason]
  defstruct [:task, :reason, waiters: []]

  @type t :: %__MODULE__{
          task: Task.t(),
          reason: reason(),
          waiters: [waiter()]
        }
end

defmodule JokenJwks.Cache.State.Scheduled do
  @moduledoc false

  @enforce_keys [:reference, :token]
  defstruct [:reference, :token]

  @type t :: %__MODULE__{
          reference: JokenJwks.Timer.timer_ref(),
          token: reference()
        }
end
