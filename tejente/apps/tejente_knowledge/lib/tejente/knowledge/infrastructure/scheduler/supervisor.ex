defmodule Tejente.Knowledge.Infrastructure.Scheduler.Supervisor do
  @moduledoc """
  Supervises the task supervisor of the runs, the gate that gives the turns (TN14), the round that shares the
  configuration of each network (PF13) and one ticker per enabled process.
  `config :tejente_knowledge, Tejente.Knowledge.Infrastructure.Scheduler, processes: [name: [interval: ms]],
  deps: {module, function}`; an interval of 0 (or none) leaves a process off.
  """
  use Supervisor

  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Infrastructure.Scheduler.{Gate, Round, Ticker}
  alias Tejente.Knowledge.Shared.Infrastructure.Repo

  def start_link(opts \\ []), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    config = Application.get_env(:tejente_knowledge, Scheduler, [])
    {m, f} = Keyword.get(config, :deps, {__MODULE__, :no_deps})

    # 10 is the pool of Ecto when none is set
    limits = Scheduler.limits(Repo.config()[:pool_size] || 10)

    opts = [
      deps: &apply(m, f, [&1]),
      networks_at_once: limits.networks_at_once,
      round: Round
    ]

    tickers =
      for {process, interval} <- Scheduler.enabled(Keyword.get(config, :processes, [])) do
        Supervisor.child_spec({Ticker, {process, interval, opts}}, id: process)
      end

    Supervisor.init(
      [
        {Task.Supervisor, name: Tejente.Knowledge.Infrastructure.Scheduler.Tasks},
        {Gate, slots: limits.slots},
        {Round, []}
        | tickers
      ],
      strategy: :one_for_one
    )
  end

  @doc false
  def no_deps(network), do: raise("no `deps` configured for the scheduler (network #{network})")
end
