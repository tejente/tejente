defmodule Tejente.Networks.Networks.Application.CreateNetwork do
  @moduledoc """
  TN6: the instance admin creates a network with its settings (areas and
  policies as in `network.json`, LLM settings, vault prefix, quotas). Ids are
  slugs; an existing id is refused.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{Lifecycle, Permissions}
  alias Tejente.Networks.Networks.Domain.Network
  alias Tejente.Networks.Roles.Domain.{Role, Templates}
  alias Tejente.Networks.Settings.Domain.{RoleUsage, Settings}
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.network.create")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         {:ok, id} <- Lifecycle.parse_id(input[:id]),
         :ok <- absent(deps, id),
         {:ok, name} <- name(input[:name]) do
      {network, events} = Network.create(id, name)
      settings = Settings.new(id.value, Map.get(input, :settings, %{}))
      deps.transaction.run(fn -> save(deps, network, events, settings) end)
    end
  end

  defp save(deps, network, events, settings) do
    # the network first: its settings reference it
    with :ok <- Tejente.Shared.UseCase.save_and_publish(deps, network, events),
         :ok <- deps.settings.save(settings),
         :ok <- seed_catalog(deps, network.id.value, settings.areas),
         do: {:ok, Network.to_primitives(network)}
  end

  # RP4, RO3: the template roles and the roles the areas it is created with name are in its catalog from the
  # start (no event: the network did not exist before, so nobody listens for them).
  defp seed_catalog(deps, network_id, areas) do
    born = Enum.map(Templates.all(), &Role.from_template(network_id, &1))
    born_ids = MapSet.new(born, & &1.id)

    named =
      for id <- areas |> Enum.flat_map(&RoleUsage.roles_of/1) |> Enum.uniq(),
          id not in born_ids,
          do: %Role{network_id: network_id, id: id, name: Role.name_from_id(id), description: nil}

    Enum.reduce_while(born ++ named, :ok, fn role, :ok ->
      case deps.roles.save(role) do
        :ok -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp absent(deps, id) do
    if deps.repository.search(id),
      do: {:error, {:already_exists, Network, id.value}},
      else: :ok
  end

  defp name(name) when is_binary(name) do
    case String.trim(name) do
      "" -> {:error, {:invalid, Network, :name}}
      trimmed -> {:ok, trimmed}
    end
  end

  defp name(_name), do: {:error, {:invalid, Network, :name}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
