defmodule JokenJwks.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _arguments) do
    children = [
      {Task.Supervisor, name: JokenJwks.RefreshTaskSupervisor}
    ]

    Supervisor.start_link(children,
      strategy: :one_for_one,
      name: JokenJwks.Supervisor
    )
  end
end
