defmodule Tejente.Knowledge.Skills.Domain.Skill do
  @moduledoc """
  A skill (SK1, SK9): a named package of instructions and scripts an agent loads, in one area. It is the
  thing the versions belong to. Pure.

  The owner is not stored: it is the owner of the area when somebody reads it, so a change of owner applies
  at once. The name is a slug, unique in its area. `level` (`optional`, `recommended`, `required`) and
  `audience` (`roles` and `people`, both empty = every agent with access to the area) are defined by the
  owner of the area; they are stored and shown, and have no other effect.

  A network may also hold one skill of kind `:system` (SS1, ADR-083): it has no area, no owner, no level and
  no audience, every member sees it and only network admins govern it. Its `area` holds the reserved value
  `network_area/0`, which is no area id, so that locks, versions and installs need no special case.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :area, :name, :created_by, :created_at]
  defstruct [
    :id,
    :area,
    :name,
    :created_by,
    :created_at,
    :archived_at,
    :archived_by,
    :archive_reason,
    kind: :area,
    level: :optional,
    audience: %{roles: [], people: []},
    history: []
  ]

  @type t :: %__MODULE__{}

  @levels [:optional, :recommended, :required]
  @name ~r/^[a-z0-9][a-z0-9-]{1,63}$/
  @role ~r/^role:[a-z0-9][a-z0-9-]*$/
  @max_audience 50

  # area ids are slugs that start with a letter or a digit: none can take this value
  @network_area "_network"

  def levels, do: @levels

  @doc "What stands for \"no area\" in the storage and the locks of the system skill."
  def network_area, do: @network_area

  @doc "Whether the skill is the one of the network, with no area (SS1)."
  @spec system?(t()) :: boolean()
  def system?(%__MODULE__{kind: kind}), do: kind == :system

  @doc "The area to show and to stamp on events: none for the system skill."
  @spec public_area(t()) :: String.t() | nil
  def public_area(%__MODULE__{kind: :system}), do: nil
  def public_area(%__MODULE__{area: area}), do: area

  @doc "A new system skill (SS1). `attrs`: `id`, `name`, `by`, `at`."
  @spec system(map()) :: {:ok, t()} | {:error, DomainError.t()}
  def system(attrs) do
    with :ok <- check_name(attrs[:name]) do
      {:ok,
       %__MODULE__{
         id: attrs.id,
         kind: :system,
         area: @network_area,
         name: attrs.name,
         created_by: attrs.by,
         created_at: attrs.at
       }}
    end
  end

  @doc "Whether `name` is a valid skill name: a slug of 2 to 64 characters."
  @spec valid_name?(term()) :: boolean()
  def valid_name?(name), do: is_binary(name) and Regex.match?(@name, name)

  @doc "A new skill. `attrs`: `id`, `area`, `name`, `by`, `at`, and optionally `level` and `audience`."
  @spec create(map()) :: {:ok, t()} | {:error, DomainError.t()}
  def create(attrs) do
    with :ok <- check_name(attrs[:name]),
         {:ok, level} <- level(attrs[:level]),
         {:ok, audience} <- audience(attrs[:audience]) do
      {:ok,
       %__MODULE__{
         id: attrs.id,
         area: attrs.area,
         name: attrs.name,
         created_by: attrs.by,
         created_at: attrs.at,
         level: level,
         audience: audience
       }}
    end
  end

  @doc "Defines the level and the audience again (the owner of the area); what is not given stays."
  @spec define(t(), map()) :: {:ok, t()} | {:error, DomainError.t()}
  def define(%__MODULE__{kind: :system} = skill, _changes),
    do:
      {:error,
       DomainError.new(
         :system_skill,
         "Skill #{skill.name} is the skill of the network: it takes no level and no audience"
       )}

  def define(%__MODULE__{} = skill, changes) do
    with {:ok, level} <- level(Map.get(changes, :level, skill.level)),
         {:ok, audience} <- audience(Map.get(changes, :audience, skill.audience)) do
      {:ok, %{skill | level: level, audience: audience}}
    end
  end

  @doc "The level and audience the owner gave, checked and normalized; only the keys that were given."
  @spec definition(map()) :: {:ok, map()} | {:error, DomainError.t()}
  def definition(given) do
    with {:ok, level} <- if(Map.has_key?(given, :level), do: level(given.level), else: {:ok, nil}),
         {:ok, audience} <-
           if(Map.has_key?(given, :audience), do: audience(given.audience), else: {:ok, nil}) do
      {:ok, Map.reject(%{level: level, audience: audience}, fn {_k, v} -> is_nil(v) end)}
    end
  end

  @doc "Whether the skill is for every agent that has access to the area."
  @spec audience_all?(t()) :: boolean()
  def audience_all?(%__MODULE__{audience: %{roles: [], people: []}}), do: true
  def audience_all?(%__MODULE__{}), do: false

  @doc """
  Whether the skill applies to the agent of this member (SK17): everyone with access to the area when the
  audience is open, else the members named in `people` or holding one of the `roles`. `actor` is
  `%{id, roles}`.
  """
  @spec applies_to?(t(), map()) :: boolean()
  def applies_to?(%__MODULE__{} = skill, actor) do
    audience_all?(skill) or actor.id in skill.audience.people or
      Enum.any?(actor.roles, &(&1 in skill.audience.roles))
  end

  @doc "Whether the owner archived the skill (SK26): it is no longer offered, followed or notified."
  @spec archived?(t()) :: boolean()
  def archived?(%__MODULE__{archived_at: at}), do: at != nil

  @doc """
  Archives the whole skill (SK26). Nothing is deleted: its versions and history stay, and `reactivate` brings it
  back. A skill that is already archived is `invalid_transition`.
  """
  @spec archive(t(), String.t(), DateTime.t(), String.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def archive(%__MODULE__{archived_at: nil} = skill, by, at, reason) do
    reason = text(reason)

    {:ok,
     %{
       skill
       | archived_at: at,
         archived_by: by,
         archive_reason: reason,
         history: skill.history ++ [entry(at, by, :archived, reason)]
     }}
  end

  def archive(%__MODULE__{} = skill, _by, _at, _reason),
    do: {:error, DomainError.new(:invalid_transition, "Skill #{skill.name} is already archived")}

  @doc "Brings an archived skill back (SK26): offered again with its latest approved version."
  @spec reactivate(t(), String.t(), DateTime.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def reactivate(%__MODULE__{archived_at: at} = skill, by, now) when at != nil do
    {:ok,
     %{
       skill
       | archived_at: nil,
         archived_by: nil,
         archive_reason: nil,
         history: skill.history ++ [entry(now, by, :reactivated, nil)]
     }}
  end

  def reactivate(%__MODULE__{} = skill, _by, _at),
    do: {:error, DomainError.new(:invalid_transition, "Skill #{skill.name} is not archived")}

  defp entry(at, by, kind, reason), do: %{at: at, by: by, kind: kind, reason: reason}

  defp text(value) do
    case String.trim(to_string(value || "")) do
      "" -> nil
      text -> text
    end
  end

  defp check_name(name) do
    if valid_name?(name),
      do: :ok,
      else:
        {:error,
         DomainError.new(
           :invalid_input,
           "name is a slug of 2 to 64 characters: lowercase letters, digits and hyphens, e.g. review-plans"
         )}
  end

  defp level(nil), do: {:ok, :optional}
  defp level(level) when level in @levels, do: {:ok, level}

  defp level(_other),
    do: {:error, DomainError.new(:invalid_input, "level is optional, recommended or required")}

  defp audience(nil), do: {:ok, %{roles: [], people: []}}

  defp audience(%{} = given) do
    roles = given |> Map.get(:roles, []) |> List.wrap() |> Enum.uniq()
    people = given |> Map.get(:people, []) |> List.wrap() |> Enum.uniq()

    cond do
      not Enum.all?(roles, &(is_binary(&1) and Regex.match?(@role, &1))) ->
        {:error,
         DomainError.new(:invalid_input, "audience roles are role:<slug>, e.g. role:partner")}

      not Enum.all?(people, &(is_binary(&1) and &1 != "")) ->
        {:error, DomainError.new(:invalid_input, "audience people are member names or actor ids")}

      length(roles) + length(people) > @max_audience ->
        {:error,
         DomainError.new(:invalid_input, "audience has at most #{@max_audience} roles and people")}

      true ->
        {:ok, %{roles: roles, people: people}}
    end
  end

  defp audience(_other),
    do:
      {:error,
       DomainError.new(:invalid_input, "audience is an object with roles and people, both lists")}
end
