defmodule Tejente.Networks.Memberships.Application.ListDirectory do
  @moduledoc """
  MB6: the members of a network for any of its members (ADR-044): name, actor id, kind and roles.
  It also carries each member's user id and the network's sharing flags, for the delivery edge to
  add e-mails or resolve one (`networks` never stores e-mails); neither leaves the edge.

  `input`: `actor` (a user or the agent key acting for one), `network`.
  """
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Application.Lifecycle
  alias Tejente.Networks.Settings.Domain.Settings
  alias Tejente.Shared.Actor

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, id} <- Lifecycle.parse_id(input[:network]),
         {:ok, network} <- Lifecycle.find(deps, id),
         true <- network.status != :deleted || {:error, {:network_deleted, id.value}},
         true <- member?(deps, input[:actor], id.value) || {:error, :not_member} do
      settings = deps.settings.search(id.value) || Settings.new(id.value, %{})

      now = deps.clock.utc_now()

      {:ok,
       %{
         show_member_emails: settings.show_member_emails,
         email_document_notices: settings.email_document_notices,
         members: Enum.map(deps.memberships.list(id.value), &entry(&1, now)),
         # of an imported network (ADR-158): by name in its history, with no access and no address
         awaiting: Enum.map(deps.memberships.awaiting(id.value), &waiting(&1, now))
       }}
    end
  end

  defp member?(deps, %{kind: kind} = actor, network) when kind in [:user, :agent],
    do: deps.memberships.search(Actor.principal_id(actor), network) != nil

  defp member?(_deps, %{kind: :system}, _network), do: true
  defp member?(_deps, _actor, _network), do: false

  defp entry(m, now),
    do: %{
      user_id: m.user_id,
      actor_id: m.actor_id,
      name: Membership.display_name(m),
      kind: m.kind,
      roles: Membership.active_roles(m, now)
    }

  defp waiting(m, now),
    do: %{
      actor_id: m.actor_id,
      name: m.name || m.actor_id,
      kind: m.kind,
      roles: Membership.active_roles(struct(Membership, m), now)
    }

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
