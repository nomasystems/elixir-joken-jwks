defmodule JokenJwks.Timer.Fake do
  @moduledoc false

  @behaviour JokenJwks.Timer

  @type scheduled_message :: %{
          reference: JokenJwks.Timer.timer_ref(),
          destination: pid(),
          message: term(),
          delay: JokenJwks.Timer.delay_ms()
        }

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_options) do
    Agent.start_link(fn -> %{} end)
  end

  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(options) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, [options]}
    }
  end

  @spec new(Agent.agent()) :: JokenJwks.Timer.t()
  def new(agent), do: {__MODULE__, agent}

  @impl true
  def send_after(agent, destination, message, delay) do
    timer_ref = make_ref()

    scheduled_message = %{
      reference: timer_ref,
      destination: destination,
      message: message,
      delay: delay
    }

    Agent.update(agent, &Map.put(&1, timer_ref, scheduled_message))
    timer_ref
  end

  @impl true
  def cancel(agent, timer_ref) do
    Agent.update(agent, &Map.delete(&1, timer_ref))
    :ok
  end

  @spec scheduled(Agent.agent()) :: [scheduled_message()]
  def scheduled(agent) do
    Agent.get(agent, &Map.values/1)
  end

  @spec fire(Agent.agent(), JokenJwks.Timer.timer_ref()) :: :ok | :not_found
  def fire(agent, timer_ref) do
    case take(agent, timer_ref) do
      {:ok, scheduled_message} ->
        send(scheduled_message.destination, scheduled_message.message)
        :ok

      :not_found ->
        :not_found
    end
  end

  defp take(agent, timer_ref) do
    Agent.get_and_update(agent, fn scheduled_messages ->
      case Map.pop(scheduled_messages, timer_ref) do
        {nil, remaining} -> {:not_found, remaining}
        {scheduled_message, remaining} -> {{:ok, scheduled_message}, remaining}
      end
    end)
  end
end
