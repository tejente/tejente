defmodule Tejente.Networks.Roles.Application.AccessModel do
  @moduledoc """
  Read-only snapshot of the role model of a network for the web's `role effective` and `role preview`
  (SPRINT-031): settings areas, the role catalog including archived roles, stored cells and visibility,
  memberships with their end dates, open invitations and the clock of the network.

  Internal to the web: the caller (the `role` tool) has already authorized and scoped the request. It
  changes nothing, writes nothing and publishes no events.
  """
  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Networks.Networks.Application.Lifecycle
  alias Tejente.Networks.Settings.Domain.Settings

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, id} <- Lifecycle.parse_id(input[:network]),
         {:ok, network} <- Lifecycle.find(deps, id),
         :ok <- not_deleted(network) do
      settings = deps.settings.search(id.value) || Settings.new(id.value, %{})
      now = deps.clock.utc_now()
      invitations = deps.invitations.list(id.value)

      {:ok,
       %{
         network: id.value,
         status: network.status,
         areas: settings.areas,
         roles: deps.roles.list(id.value),
         cells: deps.roles.cells(id.value),
         visibility: deps.roles.visibility(id.value),
         members: deps.memberships.list(id.value),
         invitations: Enum.filter(invitations, &Invitation.open?(&1, now)),
         now: now
       }}
    end
  end

  defp not_deleted(%{status: :deleted, id: id}), do: {:error, {:network_deleted, id.value}}
  defp not_deleted(_network), do: :ok

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
