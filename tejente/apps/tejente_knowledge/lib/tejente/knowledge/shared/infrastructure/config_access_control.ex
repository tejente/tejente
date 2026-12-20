defmodule Tejente.Knowledge.Shared.Infrastructure.ConfigAccessControl do
  @moduledoc """
  Who may see, decide and audit (ADR-024/032/065), from the
  `NetworkConfig` in the scope's handle: actors with their domain roles, areas with their policies, and the
  matrix (the cells of the roles and the visibility set by hand).

  The levels come from `EffectiveLevel` (ADR-065): the area lets in who it names (its owner; its audience:
  `public` is open to every actor, `internal` to persons only, any other is a role), who holds a role with a
  cell in it, and everybody when its visibility was set to `open`. A claim adds its own audience: it must
  allow the actor, unless it is the area's own, which the area has just decided. The owner of an area, and a
  person with a `decide` or `owner` cell, read all of it.

  Deciding takes being the owner or holding a `decide`/`owner` cell, as a person; agents never decide as
  owners, only through a delegation.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AccessControl

  alias Tejente.Knowledge.Shared.Domain.{EffectiveLevel, NetworkConfig}
  alias Tejente.Knowledge.Shared.Infrastructure.{ConfigAreaRegistry, Sql, SystemClock}

  @impl true
  def resolve(%{handle: config}, id) do
    case Map.fetch(config.actors, id) do
      {:ok, actor} -> {:ok, actor}
      :error -> {:error, :unknown_actor}
    end
  end

  @impl true
  def actors(%{handle: config}), do: Map.values(config.actors)

  @impl true
  def role?(%{handle: config}, role) do
    role in config.role_catalog or
      Enum.any?(config.actors, fn {_id, actor} -> role in actor.roles end) or
      Enum.any?(config.areas, &(role in [&1.owner, &1.steward]))
  end

  @impl true
  def can_see?(scope, actor, item) do
    config = current(scope)

    case ConfigAreaRegistry.get(scope, item.area) do
      nil ->
        false

      area ->
        # Who answers for the area reads what is in it, even when the audience does not name them.
        EffectiveLevel.owner?(actor, area) or EffectiveLevel.decider?(config, actor, area) or
          (EffectiveLevel.level(config, actor, area) != nil and item_allows?(actor, area, item))
    end
  end

  @impl true
  def can_decide?(scope, actor, area_id, action) do
    config = current(scope)

    case ConfigAreaRegistry.get(scope, area_id) do
      nil ->
        false

      area ->
        EffectiveLevel.owner?(actor, area) or EffectiveLevel.decider?(config, actor, area) or
          delegated?(scope, actor, area, action)
    end
  end

  @impl true
  def level(scope, actor, area_id) do
    config = current(scope)

    case ConfigAreaRegistry.get(scope, area_id) do
      nil -> nil
      area -> EffectiveLevel.level(config, actor, area)
    end
  end

  @impl true
  def can_audit?(_scope, actor), do: "role:auditor" in actor.roles

  # DS2 (ADR-068): a `discoverable` area the actor cannot read exists as a door. Its own audience and the
  # cells of its roles still decide who reads it: the level only says what who cannot read is told.
  @impl true
  def door?(%{handle: config} = scope, actor, area_id) do
    case ConfigAreaRegistry.get(scope, area_id) do
      nil ->
        false

      area ->
        Map.get(config.area_visibility, area.id) == :discoverable and
          not can_see?(scope, actor, %{
            area: area.id,
            context: [],
            visibility: area.policy.default_visibility
          })
    end
  end

  # AR5: the grants that ended are dropped before any calculation. The clock is only asked when there is one.
  defp current(%{handle: %{grants: grants} = config}) when map_size(grants) == 0, do: config

  defp current(%{handle: config} = scope) do
    clock = config.clock || SystemClock
    NetworkConfig.current(config, clock.now(scope))
  end

  defp item_allows?(actor, area, item),
    do:
      item.visibility == area.policy.default_visibility or
        EffectiveLevel.allows?(actor, item.visibility)

  defp delegated?(scope, actor, area, action) do
    area.policy.delegations
    |> Enum.filter(&(&1.to == actor.id and action in &1.actions))
    |> Enum.any?(&current?(&1, scope))
  end

  # The clock is only asked for a delegation that ends.
  defp current?(%{until: until}, scope), do: DateTime.compare(until, Sql.now(scope)) == :gt
  defp current?(_delegation, _scope), do: true
end
