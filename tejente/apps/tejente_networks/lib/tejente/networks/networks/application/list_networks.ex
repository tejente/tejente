defmodule Tejente.Networks.Networks.Application.ListNetworks do
  @moduledoc """
  WB14: the instance admin lists every network with its status and how many members it has (the admin
  screen), and whether it has and must have an OpenRouter key of its own (AIK6) and whether it was born from open registration (OR3). Deleted networks stay listed as tombstones. Never claims, never member names.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.Permissions
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.network.list")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission) do
      with_key = MapSet.new(deps.ai_keys.networks())

      {:ok,
       for n <- deps.repository.list() do
         %{
           id: n.id.value,
           name: n.name,
           status: n.status,
           origin: n.origin,
           members: length(deps.memberships.list(n.id.value)),
           ai_key: %{required: n.own_ai_key_required, set: n.id.value in with_key}
         }
       end}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
