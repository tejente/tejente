defmodule Tejente.Networks.Settings.Application.Areas do
  @moduledoc false
  # Shared steps of the area use cases: authorize the admin, load the settings, check the version the
  # screen read, validate the new list with the core's parser, save with the optimistic lock, publish.
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Roles.Domain.{Catalog, Matrix}
  alias Tejente.Networks.Settings.Domain.{RoleUsage, Settings}
  alias Tejente.NetworksContracts.AreasChanged

  @spec change(
          map(),
          map(),
          (Settings.t() -> {:ok, [map()], String.t()} | {:error, term()}),
          String.t()
        ) ::
          {:ok, map()} | {:error, term()}
  def change(input, deps, fun, change_name) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps) do
      deps.transaction.run(fn ->
        apply_change(deps, network.id.value, caller, input, fun, change_name)
      end)
    end
  end

  defp apply_change(deps, network, caller, input, fun, change_name) do
    settings = deps.settings.search(network) || Settings.new(network, %{})

    with :ok <- fresh?(settings, input[:version]),
         {:ok, areas, area_id} <- fun.(settings),
         :ok <- valid_config(deps, areas),
         :ok <- catalog_roles(deps, network, areas, area_id),
         :ok <- deps.settings.update_if_version(%{settings | areas: areas}, settings.version),
         :ok <- forget_visibility(deps, network, settings.areas, areas),
         :ok <- announce(deps, network, area_id, change_name, caller.actor_id) do
      {:ok, %{areas: areas, version: settings.version + 1, area_id: area_id}}
    end
  end

  @doc """
  A change made by the system (the core's answer to a retirement): no admin, no screen version; a lost race with
  an admin's edit is retried on the fresh settings.
  """
  def system_change(network, deps, fun, change_name, actor_id \\ "system", attempts \\ 3) do
    result =
      deps.transaction.run(fn -> apply_system(deps, network, fun, change_name, actor_id) end)

    case result do
      {:error, :stale_settings} when attempts > 1 ->
        system_change(network, deps, fun, change_name, actor_id, attempts - 1)

      other ->
        other
    end
  end

  defp apply_system(deps, network, fun, change_name, actor_id) do
    settings = deps.settings.search(network) || Settings.new(network, %{})

    with {:ok, settings2, area_id} <- fun.(settings),
         :ok <- deps.settings.update_if_version(settings2, settings.version) do
      announce(deps, network, area_id, change_name, actor_id)
    end
  end

  # `change_name` nil: the caller publishes its own event (a retirement request)
  defp announce(_deps, _network, _area_id, nil, _actor), do: :ok

  defp announce(deps, network, area_id, change_name, actor_id) do
    deps.event_bus.publish([
      %AreasChanged{
        network_id: network,
        area_id: area_id,
        change: change_name,
        actor_id: actor_id
      }
    ])
  end

  # RP3: the latest word on who reads an area wins. When the configuration changes the audience of an area (or
  # of a sub-area that inherits it), the visibility set on it by hand is dropped, so it cannot keep open an
  # area the admin has just restricted.
  defp forget_visibility(deps, network, before, areas) do
    changed =
      for %{"id" => id} <- before,
          Enum.any?(areas, &(&1["id"] == id)),
          Matrix.audience(before, id) != Matrix.audience(areas, id),
          do: id

    Enum.each(changed, fn id -> :ok = deps.roles.put_visibility(network, id, nil) end)
  end

  # RO3: the owner, the steward and the delegates the admin has just named must be in the catalog. Only the
  # area that changes is looked at, so editing one area never fails because of another's role.
  defp catalog_roles(deps, network, areas, area_id) do
    case Enum.find(areas, &(&1["id"] == area_id)) do
      nil -> :ok
      area -> Catalog.ensure(deps, network, RoleUsage.roles_of(area))
    end
  end

  defp fresh?(_settings, nil), do: :ok
  defp fresh?(%{version: version}, version), do: :ok
  defp fresh?(_settings, _stale), do: {:error, :stale_settings}

  defp valid_config(deps, areas) do
    case deps.area_validator.validate(areas) do
      :ok -> :ok
      {:error, problems} -> {:error, {:invalid_areas, problems}}
    end
  end
end
