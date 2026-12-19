defmodule Tejente.Knowledge.History.Infrastructure.AreasChangedSubscriber do
  @moduledoc """
  AR3: area changes of the `networks` context enter the history of the area. The deps of the network come from
  the composition root: `config :tejente_knowledge, #{inspect(__MODULE__)}, deps: {Module, :function}`.
  """
  use Tejente.Shared.EventSubscriber

  alias Tejente.Knowledge.History.Application.RecordAreaChange
  alias Tejente.NetworksContracts.AreasChanged

  @impl true
  def name, do: "knowledge.areas_changed"

  @impl true
  def subscribed_to, do: [AreasChanged]

  @impl true
  def handle(%AreasChanged{} = event) do
    {m, f} = :tejente_knowledge |> Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:deps)
    handle(event, apply(m, f, [event.network_id]))
  end

  @doc "Handles `event` with explicit deps (tests): needs `uow`, `events`, `clock`, `ids`."
  def handle(%AreasChanged{} = event, deps) do
    RecordAreaChange.run(deps, %{area: event.area_id, change: event.change, actor: event.actor_id})
  end
end
