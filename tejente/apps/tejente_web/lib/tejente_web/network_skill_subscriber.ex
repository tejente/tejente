defmodule TejenteWeb.NetworkSkillSubscriber do
  @moduledoc """
  SS6 (ADR-084): a created network gets its skill. It lives in the web because the text needs the
  description of the network and the address it is served at. Idempotent: a redelivery publishes nothing;
  a failure is returned so the outbox retries, and the next boot tries again.
  """
  use Tejente.Shared.EventSubscriber

  alias Tejente.NetworksContracts.NetworkCreated

  @impl true
  def name, do: "web.network_skill"

  @impl true
  def subscribed_to, do: [NetworkCreated]

  @impl true
  def handle(%NetworkCreated{network_id: id}), do: TejenteWeb.NetworkSkill.ensure(id)
end
