defmodule Tejente.Networks.Memberships.Application.ListAwaiting do
  @moduledoc """
  NI18 (ADR-158, ADR-159): those of an imported network who wait to be invited, for its administrators only:
  their name, e-mail, whether they would administer the network, the roles an invitation would give them, those
  that ended (not given back) and those the network no longer gives (dropped), and how their invitation stands
  (`:none`, `:pending`, `:expired`).

  `input`: `actor`, `network`.
  """
  alias Tejente.Networks.Memberships.Application.{Awaiting, Invitations}
  alias Tejente.Networks.Memberships.Domain.Membership

  @spec run(map(), map()) :: {:ok, [map()]} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps) do
      network = network.id.value
      now = Invitations.now(deps)
      given = MapSet.new(for r <- deps.roles.list(network), r.state != :archived, do: r.id)

      {:ok, Enum.map(deps.memberships.awaiting(network), &entry(deps, network, &1, given, now))}
    end
  end

  @doc false
  def roles(member, given, now) do
    active = Membership.active_roles(struct(Membership, member), now)
    {roles, gone} = Enum.split_with(active, &MapSet.member?(given, &1))
    %{roles: roles, gone: gone, ended: member.roles -- active}
  end

  defp entry(deps, network, member, given, now) do
    member
    |> Map.take([:actor_id, :email, :kind, :admin])
    |> Map.put(:name, member.name || member.actor_id)
    |> Map.merge(roles(member, given, now))
    |> Map.put(:invitation, invitation(deps, network, member.actor_id))
  end

  defp invitation(deps, network, actor_id) do
    pending = Awaiting.pending(deps, network, actor_id)

    cond do
      pending == [] -> :none
      Enum.any?(pending, &Awaiting.open?(deps, &1)) -> :pending
      true -> :expired
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
