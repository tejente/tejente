defmodule Tejente.Networks.Networks.Application.NewNetwork do
  @moduledoc false
  # What the two ways of creating a network share: `CreateNetwork` (the instance) and `OpenNetwork` (whoever
  # registers).
  alias Tejente.Networks.Networks.Application.Lifecycle
  alias Tejente.Networks.Networks.Domain.Network
  alias Tejente.Networks.Roles.Domain.{Role, Templates}
  alias Tejente.Networks.Settings.Domain.RoleUsage

  @doc "The id and the name of a network that can be created with them."
  def parse(input, deps) do
    with {:ok, id} <- Lifecycle.parse_id(input[:id]),
         :ok <- absent(deps, id),
         {:ok, name} <- name(input[:name]),
         do: {:ok, id, name}
  end

  def absent(deps, id) do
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

  @doc "Stores it with its settings and its catalog, inside the transaction of the caller."
  def save(deps, network, events, settings) do
    # the network first: its settings reference it
    with :ok <- Tejente.Shared.UseCase.save_and_publish(deps, network, events),
         :ok <- deps.settings.save(settings),
         do: seed_catalog(deps, network.id.value, settings.areas)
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
end
