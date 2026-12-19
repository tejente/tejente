defmodule Tejente.Networks.Settings.Application.RolesInUse do
  @moduledoc """
  AR9 (ADR-035 plan): the roles the areas of a network use, for the members screen. A role may be an
  area's owner or steward, or the target of a delegation in its policy; the catalog suggests them when
  an admin grants a role and warns before taking away one that owns areas.

  It reads the network's settings only: never claims, never members. `input`: `actor`, `network`.
  Returns `{:ok, [%{role, owned, stewarded, delegated}]}` sorted by role, one entry per `role:*` in use.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Settings.Domain.{RoleUsage, Settings}

  @spec run(map(), map()) :: {:ok, [map()]} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps) do
      settings = deps.settings.search(network.id.value) || Settings.new(network.id.value, %{})
      {:ok, collect(settings.areas)}
    end
  end

  defp collect(areas) do
    areas
    |> RoleUsage.by_role()
    |> Enum.map(fn {role, usage} ->
      %{
        role: role,
        owned: length(usage.owned),
        stewarded: length(usage.stewarded),
        delegated: length(usage.delegated)
      }
    end)
    |> Enum.sort_by(& &1.role)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
