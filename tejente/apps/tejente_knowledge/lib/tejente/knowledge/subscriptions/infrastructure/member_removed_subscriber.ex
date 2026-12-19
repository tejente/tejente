defmodule Tejente.Knowledge.Subscriptions.Infrastructure.MemberRemovedSubscriber do
  @moduledoc """
  MB3: a member removed from a network loses their subscriptions in the core. The deps of the network
  come from the composition root: `config :tejente_knowledge, #{inspect(__MODULE__)}, deps: {Module, :function}`
  (called with the network id). Idempotent (at-least-once delivery).
  """
  use Tejente.Shared.EventSubscriber

  alias Tejente.Knowledge.Subscriptions.Application.RemoveMemberSubscriptions
  alias Tejente.NetworksContracts.MemberRemoved

  @impl true
  def name, do: "knowledge.member_removed"

  @impl true
  def subscribed_to, do: [MemberRemoved]

  @impl true
  def handle(%MemberRemoved{} = event) do
    {m, f} = :tejente_knowledge |> Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:deps)
    handle(event, apply(m, f, [event.network_id]))
  end

  @doc "Handles `event` with explicit deps (tests): needs `uow` and `subscriptions`."
  def handle(%MemberRemoved{actor_id: actor_id}, deps) do
    {:ok, _} = RemoveMemberSubscriptions.run(deps, actor_id)
    :ok
  end
end
