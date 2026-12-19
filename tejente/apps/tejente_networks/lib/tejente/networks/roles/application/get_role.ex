defmodule Tejente.Networks.Roles.Application.GetRole do
  @moduledoc """
  RO1, RO8: one role for its page: who holds it, which areas it answers for (owner, steward or delegate)
  and whether it answers for areas while nobody holds it (`without_holders`, a warning, never a block).
  `input`: `actor`, `network`, `role_id`. Returns `{:ok, %{role, holders, areas, invitations, without_holders}}`
  and, for the card (RP1, RP2, RP10): `card` (state, template, archived_at), `matrix` (one entry per area, see
  `Matrix.of_role/4`), `owns` (the areas whose owner it is) and `history` (newest first).
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Roles.Application.CatalogAdmin
  alias Tejente.Networks.Roles.Domain.Matrix

  @history 50

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, network, _actor} <- CatalogAdmin.admin(input, deps, :read),
         {:ok, role} <- CatalogAdmin.find(deps, network, input[:role_id]) do
      usage = CatalogAdmin.usage(deps, network, role.id)

      {:ok,
       %{
         role: CatalogAdmin.to_map(role),
         card: %{state: role.state, template: role.template, archived_at: role.archived_at},
         matrix:
           Matrix.of_role(
             CatalogAdmin.settings(deps, network).areas,
             role,
             deps.roles.cells(network),
             deps.roles.visibility(network)
           ),
         owns: for(a <- usage.areas, a.owner, do: a.id),
         history:
           for(
             h <- deps.roles.history(network, role.id, @history),
             do: Map.take(h, [:actor_id, :action, :reason, :changes, :at])
           ),
         assignments:
           for(
             h <- deps.memberships.assignment_history(network, role_id: role.id, limit: @history),
             do:
               Map.take(h, [
                 :id,
                 :actor_id,
                 :role_id,
                 :action,
                 :by,
                 :reason,
                 :until,
                 :at
               ])
           ),
         holders:
           for(
             m <- usage.members,
             do: %{
               actor_id: m.actor_id,
               name: Membership.display_name(m),
               kind: m.kind,
               until: Membership.role_until(m, role.id)
             }
           ),
         areas: usage.areas,
         invitations: usage.invitations,
         without_holders:
           usage.members == [] and Enum.any?(usage.areas, &(&1.owner or &1.steward))
       }}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
