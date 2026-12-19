defmodule Tejente.Knowledge.Shared.Domain.EffectiveLevel do
  @moduledoc """
  What an actor may do in an area (RP13-RP16, ADR-065), pure: the one calculation behind
  `ConfigAccessControl` and every use case that asks for `propose` or `write`. Levels are cumulative:
  `:read < :propose < :write < :decide < :owner`; `nil` is no access. There is no denial: the level is the
  highest of what grants it, capped by the layer of the key.

  * **Person**: `:owner` for who answers for the area; the cells of their roles (already inherited and
    restricted by `networks`, ADR-065); and `:write` when the area configuration itself lets them in (its
    audience, or visibility `open`), which is what that door gave before the matrix.
  * **Key**: an agent acting with a key never goes above its person; `key_ceilings` holds, per actor, the
    highest level the key allows.

  * **Access grant** (AR5, ADR-069): a person given access for a request adds its level where the grant
    reaches (`GrantScope`). `config.grants` holds only the current ones (`NetworkConfig.current/2`).

  Delegations are not here: they give single actions (`can_decide?`).
  """
  alias Tejente.Knowledge.Shared.Domain.{Area, GrantScope, NetworkConfig}

  @levels [:read, :propose, :write, :decide, :owner]
  @door :write

  @type level :: :read | :propose | :write | :decide | :owner
  @type actor :: %{id: String.t(), kind: :person | :agent, roles: [String.t()]}

  @spec rank(level() | nil) :: non_neg_integer()
  def rank(nil), do: 0
  def rank(level), do: Enum.find_index(@levels, &(&1 == level)) + 1

  @doc "Whether `level` gives what `needed` asks."
  @spec includes?(level() | nil, level()) :: boolean()
  def includes?(level, needed), do: rank(level) >= rank(needed)

  @doc "The effective level of `actor` in `area`: the person's, capped by the key."
  @spec level(NetworkConfig.t(), actor(), Area.t()) :: level() | nil
  def level(%NetworkConfig{} = config, actor, %Area{} = area),
    do: effective(config, actor, area).level

  @doc """
  The same calculation as `level/3`, with the layers that produce it (SPRINT-031): the person's level and
  where it comes from (`sources`), the ceiling of the key when one acts (`key`) and the resulting `level`.
  `key_limited` is true when the key lowers the person's level. `level/3` is this function's `level`.
  """
  @spec effective(NetworkConfig.t(), actor(), Area.t()) :: %{
          person: level() | nil,
          key: level() | nil,
          level: level() | nil,
          key_limited: boolean(),
          sources: [source()]
        }
  def effective(%NetworkConfig{} = config, actor, %Area{} = area) do
    sources = sources(config, actor, area)
    person = sources |> Enum.map(& &1.level) |> highest()
    key = Map.get(config.key_ceilings, actor.id)
    level = if key, do: lower(person, key), else: person

    %{
      person: person,
      key: key,
      level: level,
      key_limited: not is_nil(key) and rank(key) < rank(person),
      sources: sources
    }
  end

  @type source :: %{
          required(:kind) => :owner | :door | :cell | :grant,
          required(:level) => level(),
          required(:role) => String.t() | nil,
          required(:why) =>
            :owner | :open | :public | :internal | :audience | :cell | :grant | nil,
          optional(:grant) => map()
        }

  @doc "Who answers for the area: a person with its owner role."
  @spec owner?(actor(), Area.t()) :: boolean()
  def owner?(actor, area), do: actor.kind == :person and area.owner in actor.roles

  @doc "A person with a `decide` or `owner` cell; agents never decide as owners."
  @spec decider?(NetworkConfig.t(), actor(), Area.t()) :: boolean()
  def decider?(config, actor, area),
    do:
      actor.kind == :person and
        Enum.any?(cell_sources(config, actor, area), &includes?(&1.level, :decide))

  defp sources(config, actor, area) do
    if owner?(actor, area) do
      [%{kind: :owner, level: :owner, role: area.owner, why: :owner}]
    else
      door = if door?(config, actor, area), do: [door_source(config, area)], else: []
      door ++ cell_sources(config, actor, area) ++ grant_sources(config, actor, area)
    end
  end

  # The door of the area configuration: it always gives `write` (ADR-065).
  defp door_source(config, area) do
    case Map.get(config.area_visibility, area.id) do
      nil ->
        door_by_visibility(area.policy.default_visibility)

      :open ->
        %{kind: :door, level: @door, role: nil, why: :open}

      _restricted ->
        %{
          kind: :door,
          level: @door,
          role: area.policy.default_visibility,
          why: :audience
        }
    end
  end

  defp door_by_visibility("public"), do: %{kind: :door, level: @door, role: nil, why: :public}
  defp door_by_visibility("internal"), do: %{kind: :door, level: @door, role: nil, why: :internal}

  defp door_by_visibility(role),
    do: %{kind: :door, level: @door, role: role, why: :audience}

  defp cell_sources(config, actor, area) do
    for role <- actor.roles, level = config.role_cells[{role, area.id}] do
      %{kind: :cell, level: level, role: role, why: :cell}
    end
  end

  defp grant_sources(config, actor, area) do
    case Map.get(config.grants, actor.id, []) do
      [] ->
        []

      grants ->
        areas = Map.new(config.areas, &{&1.id, &1})

        for grant <- GrantScope.covering(areas, config.closed_areas, grants, area.id),
            do: %{kind: :grant, level: grant.level, role: nil, why: :grant, grant: grant}
    end
  end

  defp highest(levels), do: Enum.max_by(levels, &rank/1, fn -> nil end)

  # Who the area configuration lets in without any cell: its audience, or the visibility set by hand
  # (`invisible` and `discoverable` take away what `public` and `internal` imply, never what a role names).
  defp door?(config, actor, area) do
    case Map.get(config.area_visibility, area.id) do
      nil -> allows?(actor, area.policy.default_visibility)
      :open -> true
      _restricted -> area.policy.default_visibility in actor.roles
    end
  end

  @doc """
  Whether an audience lets the actor in: `public` is open to everyone, `internal` to persons only (an agent,
  the external collaborator, is not internal), any other is a role.
  """
  @spec allows?(actor(), String.t()) :: boolean()
  def allows?(_actor, "public"), do: true
  def allows?(%{kind: :person}, "internal"), do: true
  def allows?(_actor, "internal"), do: false
  def allows?(actor, visibility), do: visibility in actor.roles

  defp lower(a, b), do: if(rank(a) <= rank(b), do: a, else: b)
end
