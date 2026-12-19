defmodule Tejente.Networks.Networks.Application.ListNetworks do
  @moduledoc """
  WB14: the instance admin lists every network with its status and how many members it has (the admin
  screen). Deleted networks stay listed as tombstones. Never claims, never member names.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.Permissions
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.network.list")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission) do
      {:ok,
       for n <- deps.repository.list() do
         %{
           id: n.id.value,
           name: n.name,
           status: n.status,
           members: length(deps.memberships.list(n.id.value))
         }
       end}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
