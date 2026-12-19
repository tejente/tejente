defmodule TejenteWeb.PubSubRelay do
  @moduledoc """
  Event subscriber living in the web layer: re-broadcasts processed domain
  events on Phoenix.PubSub so LiveViews refresh only once the change is
  persisted (R7). Configured as a subscriber of every outbox.
  """
  use Tejente.Shared.EventSubscriber

  @topic "domain_events"

  def topic, do: @topic

  @doc "The topic of one network (ADR-031): its LiveViews and MCP clients never see another's."
  def topic(network_id), do: @topic <> ":" <> network_id

  @impl true
  def name, do: "web.pubsub_relay"

  @impl true
  def subscribed_to do
    [
      # the admin screens refresh when areas or members change
      Tejente.NetworksContracts.AreasChanged,
      Tejente.NetworksContracts.AreaRetirementRequested,
      Tejente.NetworksContracts.MemberRemoved,
      Tejente.NetworksContracts.MemberChanged,
      Tejente.NetworksContracts.RoleCreated,
      Tejente.NetworksContracts.RoleUpdated,
      Tejente.NetworksContracts.RoleDeleted,
      Tejente.NetworksContracts.RoleGranted,
      Tejente.NetworksContracts.RoleRevoked,
      Tejente.NetworksContracts.RoleExpired,
      Tejente.NetworksContracts.NetworkRenamed,
      Tejente.NetworksContracts.NetworkSettingsChanged,
      Tejente.KnowledgeContracts.AreaRetirementConfirmed,
      Tejente.KnowledgeContracts.AreaRetirementRejected
      # hex:events
    ]
  end

  @impl true
  def handle(event),
    do:
      Phoenix.PubSub.broadcast(
        TejenteWeb.PubSub,
        topic_of(event),
        {:domain_event, event}
      )

  # Events of a network go to that network's topic only; the others to the general one.
  defp topic_of(%{network_id: network_id}) when is_binary(network_id), do: topic(network_id)
  defp topic_of(_event), do: @topic

  @doc "A network has new events (`Tejente.Knowledge.Shared.Infrastructure.EventNotifier`): its screens refresh."
  def network_changed(network_id),
    do:
      Phoenix.PubSub.broadcast(
        TejenteWeb.PubSub,
        topic(network_id),
        {:network_changed, network_id}
      )

  def subscribe, do: Phoenix.PubSub.subscribe(TejenteWeb.PubSub, @topic)

  def subscribe(network_id),
    do: Phoenix.PubSub.subscribe(TejenteWeb.PubSub, topic(network_id))
end
