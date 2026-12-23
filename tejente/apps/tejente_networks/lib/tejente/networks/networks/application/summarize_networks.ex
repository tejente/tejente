defmodule Tejente.Networks.Networks.Application.SummarizeNetworks do
  @moduledoc """
  WB22: each network with its name, its status and whether some member is its administrator, for the menu
  of the instance. Two reads however many networks there are; nothing about people and nothing of their
  content. `input`: `actor` (who may list networks).
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.Permissions
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.network.list")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission) do
      administered = MapSet.new(deps.memberships.networks_with_admin())

      {:ok,
       for n <- deps.repository.list() do
         %{
           id: n.id.value,
           name: n.name,
           status: n.status,
           has_admin: MapSet.member?(administered, n.id.value)
         }
       end}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
