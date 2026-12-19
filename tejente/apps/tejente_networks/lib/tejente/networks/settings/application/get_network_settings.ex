defmodule Tejente.Networks.Settings.Application.GetNetworkSettings do
  @moduledoc """
  NS1, NS6: what the screen «Ajustes de la red» shows its admin: name, status, how many members and areas,
  the description and the defaults of the network (`nil` = never set). `input`: `actor`, `network`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Settings.Domain.Settings

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps) do
      id = network.id.value
      settings = deps.settings.search(id) || Settings.new(id, %{})

      {:ok,
       %{
         id: id,
         name: network.name,
         status: network.status,
         members: length(deps.memberships.list(id)),
         areas: length(settings.areas),
         description: settings.description,
         default_ttl: settings.default_ttl,
         default_level: settings.default_level,
         escalation_deadline: settings.escalation_deadline,
         expiry_warning: settings.expiry_warning
       }}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
