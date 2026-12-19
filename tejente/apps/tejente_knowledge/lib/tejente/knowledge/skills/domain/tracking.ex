defmodule Tejente.Knowledge.Skills.Domain.Tracking do
  @moduledoc """
  Who carries what and who is late (SK15, SK17). Pure.

  An agent is **behind** when it carries less than what its channel offers, or a version that was retired. An
  agent that reported nothing, or only a trial, is neither. A **person** is `missing` when none of their
  agents declared the skill: the library only knows an agent once it installs or reports, so a person who
  never did is the one who does not have it. Only the people the skill applies to (its `audience`) count.
  """
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillInstall, SkillVersion}

  @type standing :: :none | :current | :behind | :retired

  @doc "Where the agent stands against the versions of its skill."
  @spec standing(SkillInstall.t(), [SkillVersion.t()]) :: standing()
  def standing(%SkillInstall{version: nil}, _versions), do: :none

  def standing(%SkillInstall{} = install, versions) do
    carried = Enum.find(versions, &(&1.id == install.version_id))
    offered = offered(versions, install)

    cond do
      carried == nil -> :none
      carried.state == :retired -> :retired
      offered == nil -> :current
      newer?(offered, carried) -> :behind
      true -> :current
    end
  end

  @doc "What the agent is offered: the greatest approved version of its channel that suits it (SK28)."
  @spec offered([SkillVersion.t()], SkillInstall.t()) :: SkillVersion.t() | nil
  def offered(versions, %SkillInstall{} = install),
    do: SkillVersion.latest_approved(versions, install.channel, SkillInstall.profile_of(install))

  defp newer?(a, b) do
    {:ok, va} = SkillVersion.parse(a.version)
    {:ok, vb} = SkillVersion.parse(b.version)
    Version.compare(va, vb) == :gt
  end

  @doc """
  The follow-up of a skill: `by_version` (how many agents carry each version), `behind` (the agents of who the
  skill applies to that are late, with what they carry, what they are offered and its deadline) and `missing`
  (the people it applies to with no agent carrying it). `deadline` is the one of the version a stable agent
  is offered (SK27), only for a required skill: it points, it never blocks. `actors` are the people with access to the area, `%{id, roles}`.
  """
  @spec report(Skill.t(), [SkillVersion.t()], [SkillInstall.t()], [map()]) :: map()
  def report(%Skill{} = skill, versions, installs, actors) do
    official = Enum.filter(installs, &SkillInstall.official?/1)
    applicable = for a <- actors, Skill.applies_to?(skill, a), do: a.id
    carrying = MapSet.new(official, & &1.actor)

    %{
      by_version: Enum.frequencies_by(official, & &1.version),
      behind:
        for(
          i <- official,
          i.actor in applicable,
          standing(i, versions) in [:behind, :retired],
          offered = offered(versions, i),
          do: %{
            actor: i.actor,
            key_id: i.key_id,
            agent: i.key_name,
            version: i.version,
            offered: offered && offered.version,
            due: deadline_of(skill, offered)
          }
        ),
      missing: for(id <- applicable, not MapSet.member?(carrying, id), do: id),
      deadline: deadline_of(skill, SkillVersion.latest_approved(versions, :stable))
    }
  end

  defp deadline_of(%Skill{level: :required}, %SkillVersion{deadline: deadline}), do: deadline
  defp deadline_of(_skill, _version), do: nil
end
