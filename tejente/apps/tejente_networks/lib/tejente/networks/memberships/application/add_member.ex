defmodule Tejente.Networks.Memberships.Application.AddMember do
  @moduledoc """
  Gives a user a place in a network as a domain actor with domain roles
  (ADR-032). One membership per (user, network) and one user per actor id in a
  network; a deleted network takes no members. Only an admin of that network, by membership, or the system
  actor adds one (AUTH22): the instance account invites the first administrator instead. A platform account is refused,
  `{:error, :account_not_eligible}` (AUTH21): the account is locked, then asked about.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Memberships.Application.{Eligibility, Invitations, NetworkAdmin}
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Networks.Application.Lifecycle
  alias Tejente.Networks.Roles.Domain.Catalog

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, network_id} <- Lifecycle.parse_id(input[:network]),
         :ok <- authorize(input[:actor], network_id.value, deps),
         {:ok, network} <- Lifecycle.find(deps, network_id),
         :ok <- not_deleted(network),
         {:ok, m} <-
           Membership.new(%{
             user_id: input[:user_id],
             network_id: network.id.value,
             actor_id: input[:actor_id],
             kind: input[:kind],
             roles: Map.get(input, :roles, []),
             admin: input[:admin] == true
           }),
         :ok <- Catalog.ensure(deps, m.network_id, m.roles),
         :ok <- unique(deps, m) do
      deps.transaction.run(fn -> save(deps, input[:actor], m) end)
    end
  end

  defp save(deps, actor, m) do
    with :ok <- deps.account_lock.lock(m.user_id),
         :ok <- Eligibility.check(deps, m.user_id),
         :ok <- deps.memberships.save(m) do
      Invitations.log(deps, m.network_id, %{
        event: "member.added",
        by: Invitations.who(actor, m.network_id, deps),
        on: m.actor_id,
        detail: %{"kind" => to_string(m.kind), "roles" => m.roles, "admin" => m.admin}
      })
    end
  end

  defp authorize(%{kind: :system}, _network, _deps), do: :ok

  defp authorize(actor, network, deps) do
    with {:ok, _admin} <- NetworkAdmin.authorize(actor, network, deps), do: :ok
  end

  defp not_deleted(%{status: :deleted, id: id}), do: {:error, {:network_deleted, id.value}}
  defp not_deleted(_network), do: :ok

  defp unique(deps, m) do
    cond do
      deps.memberships.search(m.user_id, m.network_id) ->
        {:error, {:already_exists, Membership, m.user_id}}

      deps.memberships.search_actor(m.network_id, m.actor_id) ->
        {:error, {:already_exists, Membership, m.actor_id}}

      Enum.any?(deps.memberships.list(m.network_id), &Membership.called?(&1, m.actor_id)) ->
        {:error, {:already_exists, Membership, m.actor_id}}

      Invitations.waiting_called?(deps, m.network_id, m.actor_id) ->
        {:error, {:already_exists, Membership, m.actor_id}}

      deps.memberships.actor_reserved?(m.network_id, m.actor_id) ->
        {:error, {:already_exists, Membership, m.actor_id}}

      true ->
        :ok
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
