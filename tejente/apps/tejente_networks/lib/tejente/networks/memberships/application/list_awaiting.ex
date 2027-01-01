defmodule Tejente.Networks.Memberships.Application.ListAwaiting do
  @moduledoc """
  NI18 (ADR-158, ADR-159): those of an imported network who wait to be invited, for its administrators only:
  their name, e-mail, whether they would administer the network, the roles an invitation would give them, those
  that ended (not given back) and those the network no longer gives (dropped), and how their invitation stands
  (`:none`, `:pending`, `:expired`). `governs` says that they would own or decide in some area, through a role of
  that invitation (`Matrix`: the configuration of the areas, the cells and the template) or a delegation that
  names them: a name from a package says nothing of what it gives.

  `input`: `actor`, `network`.
  """
  alias Tejente.Networks.Memberships.Application.{Awaiting, Invitations}
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Roles.Domain.Matrix

  @spec run(map(), map()) :: {:ok, [map()]} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps) do
      network = network.id.value
      now = Invitations.now(deps)
      given = MapSet.new(for r <- deps.roles.list(network), r.state != :archived, do: r.id)

      areas = areas(deps, network)
      governing = governing_roles(deps, network, areas)

      {:ok,
       for member <- deps.memberships.awaiting(network) do
         found = entry(deps, network, member, given, now)

         governs =
           Enum.any?(found.roles, &MapSet.member?(governing, &1)) or
             delegated?(areas, member.actor_id, now)

         Map.put(found, :governs, governs)
       end}
    end
  end

  @doc false
  def roles(member, given, now) do
    active = Membership.active_roles(struct(Membership, member), now)
    {roles, gone} = Enum.split_with(active, &MapSet.member?(given, &1))
    %{roles: roles, gone: gone, ended: member.roles -- active}
  end

  defp areas(deps, network) do
    case deps.settings.search(network) do
      nil -> []
      settings -> settings.areas
    end
  end

  # `role:admin` and a template that reaches every area govern also a network with no area yet
  defp governing_roles(deps, network, areas) do
    cells = deps.roles.cells(network)
    visibility = deps.roles.visibility(network)

    for role <- deps.roles.list(network),
        role.id == "role:admin" or role.area_scope == :all or
          decides?(Matrix.of_role(areas, role, cells, visibility)),
        into: MapSet.new(),
        do: role.id
  end

  defp decides?(row), do: Enum.any?(row, &Matrix.includes?(&1.level, "decide"))

  # a delegation names the actor, and lets them decide while it lasts
  defp delegated?(areas, actor_id, now) do
    Enum.any?(areas, fn area ->
      Enum.any?(
        get_in(area, ["policy", "delegations"]) || [],
        &(&1["to"] == actor_id and current?(&1["until"], now))
      )
    end)
  end

  defp current?(nil, _now), do: true

  defp current?(until, now) do
    case DateTime.from_iso8601(until) do
      {:ok, until, _} -> DateTime.compare(until, now) == :gt
      _ -> false
    end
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
