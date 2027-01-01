defmodule Tejente.Knowledge.Infrastructure.PendingTrays do
  @moduledoc """
  The processes that keep the trays of `pending` (ADR-073): one per network, started when there is something
  to do, and a listener that wakes them. A write never waits for them: it only leaves its event in the queue
  (a trigger), in its own transaction.

  `config :tejente_knowledge, #{inspect(__MODULE__)}, start: true, deps: {module, function}, poll_ms: 5_000`
  (`module.function(network_id)` builds the `Deps` of a network). The poll covers a lost notification and,
  after a restart, what was left undone: the queue and the trays asked for are in the database.
  """
  use Supervisor

  alias Tejente.Knowledge.Infrastructure.PendingTrays.{Listener, Worker}
  alias Tejente.Knowledge.Infrastructure.Stores
  alias Tejente.Knowledge.Pending.Application.ApplyChanges
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoNetworkStatus, SystemClock}

  @registry __MODULE__.Registry
  @workers __MODULE__.Workers

  @doc "Options override the config: `deps` (`network_id -> Deps`), `poll_ms`, `listen`."
  def start_link(opts \\ []), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  What the process of `network` does when woken (PF12): with nothing waiting, one read of its trays and no
  `deps` built, so no configuration loaded; `:idle`. A network still being imported (NI2) is not open: nothing
  of it can be loaded yet, and what waits stays waiting until it is.
  """
  def poll(network, deps) do
    scope = Scope.new(network)
    %{trays: trays} = Stores.postgres()
    now = SystemClock.now(scope)

    if trays.waiting?(scope, now) and EctoNetworkStatus.status(scope) != :importing,
      do: ApplyChanges.run(deps.(network)),
      else: :idle
  end

  @doc "Tells the process of `network` to apply what changed."
  def wake(network, deps) do
    GenServer.cast(process_of(network, deps), :wake)
  end

  @doc "The process of `network`, started when it is not running."
  def process_of(network, deps) do
    case DynamicSupervisor.start_child(@workers, {Worker, {network, deps}}) do
      {:ok, pid} -> pid
      {:error, {:already_started, pid}} -> pid
    end
  end

  @doc false
  def name(network), do: {:via, Registry, {@registry, network}}

  @impl true
  def init(opts) do
    config = Keyword.merge(Application.get_env(:tejente_knowledge, __MODULE__, []), opts)

    Supervisor.init(
      [
        {Registry, keys: :unique, name: @registry},
        {DynamicSupervisor, name: @workers},
        {Listener, config}
      ],
      strategy: :rest_for_one
    )
  end
end
