defmodule TejenteWeb.RoleExpiredNotifier do
  @moduledoc """
  SPRINT-030: when a role assignment reaches its `until`, `ExpireRoles` publishes `RoleExpired` in the
  networks outbox; this subscriber tells the member by e-mail (when mail is configured), as
  `DocumentNotifier` does for document notices. A missing member or account or mail off is a no-op:
  the event stays delivered and the access is already closed. A failed mail returns the error so the
  outbox retries it (at-least-once).
  """
  use Tejente.Shared.EventSubscriber

  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.NetworksContracts.RoleExpired
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Directory, Mail}
  alias TejenteWeb.Mail.RoleExpiredMail

  @impl true
  def name, do: "web.role_expired_notifier"

  @impl true
  def subscribed_to, do: [RoleExpired]

  @impl true
  def handle(%RoleExpired{network_id: network, actor_id: actor_id, role_id: role_id}) do
    with {:ok, %{members: members}} <-
           ListDirectory.run(%{actor: Actor.system(), network: network}),
         %{} = member <- Enum.find(members, &(&1.actor_id == actor_id)),
         email when is_binary(email) <- Directory.emails([member])[member.user_id] do
      notify(network, role_id, email)
    else
      _ -> :ok
    end
  end

  defp notify(network, role_id, email) do
    if Mail.enabled_for?(network) do
      Mail.deliver_for(
        network,
        RoleExpiredMail.build(%{
          email: email,
          network_name: network_name(network),
          role: role_id,
          locale: Mail.recipient_locale(email)
        })
      )
    else
      :ok
    end
  end

  defp network_name(network) do
    case LoadNetworkConfig.run(network) do
      {:ok, %{name: name}} -> name
      _ -> network
    end
  end
end
