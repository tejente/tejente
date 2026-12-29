defmodule Tejente.Knowledge.Skills.Application.Rollout do
  @moduledoc """
  A new approved version reaches who carries an older one (SK18): each agent whose installed version is older
  gets a handoff **anchored to the skill**, sent by the network itself (SK32): it says it comes from the network,
  not from the owner who approved, it counts against nobody's hour and has no limit, so every agent behind is
  told however many there are. It is a request to weigh, never an order, and nothing is installed by itself: the
  person who owns the agent decides.

  It runs **after** the approval is committed and outside its locks. A handoff that cannot be sent (the
  recipient does not see the area any more) never undoes the approval: the result says which failed and why.
  Nothing is retried by itself; running this again by hand is safe. Nothing goes to an agent already on that version or newer,
  to one that carries nothing, to a trial, or to one on the stable channel for a beta version. The
  `request_id` of each handoff is `skill_update:<version id>:<member>:<key id>`, so repeating the approval,
  or running this again, sends nothing twice. Whoever approves is not told about their own agents. Nothing goes
  to an agent that cannot take the version (it asks for something the agent does not have, SK28), nor about an
  archived skill (SK26).

  Returns `[%{to, agent, status}]` with status `:sent`, `:self` or `{:failed, code}`.
  """
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillInstall, SkillVersion}

  @spec run(Deps.t(), String.t(), String.t(), map()) :: [map()]
  def run(%Deps{} = d, actor_id, version_id, _opts \\ %{}) do
    version = d.skills.get_version(d.scope, version_id)

    skill = version && d.skills.get(d.scope, version.skill_id)

    if (version && version.state == :approved) and not Skill.archived?(skill) do
      versions = d.skills.versions(d.scope, skill.id)

      for install <- d.skills.installs(d.scope, skill.id),
          behind?(install, version, versions) do
        %{
          to: install.actor,
          agent: install.key_name,
          status: send_one(d, actor_id, skill, version, install)
        }
      end
    else
      []
    end
  end

  # what the agent carries is older, and its channel is one that this version is offered on
  defp behind?(%SkillInstall{version: nil}, _version, _versions), do: false

  defp behind?(%SkillInstall{} = install, %SkillVersion{} = version, versions) do
    carried = Enum.find(versions, &(&1.id == install.version_id))

    carried != nil and carried.id != version.id and
      (version.channel == :stable or install.channel == :beta) and older?(carried, version) and
      SkillVersion.compatible?(version, SkillInstall.profile_of(install))
  end

  defp older?(a, b) do
    {:ok, va} = SkillVersion.parse(a.version)
    {:ok, vb} = SkillVersion.parse(b.version)
    Version.compare(va, vb) == :lt
  end

  defp send_one(_d, actor_id, _skill, _version, %{actor: actor_id}), do: :self

  defp send_one(d, _actor_id, skill, version, install) do
    cmd = %{
      request_id: "skill_update:#{version.id}:#{install.actor}:#{install.key_id}",
      to: install.actor,
      skill_id: skill.id,
      agent: %{id: install.key_id, name: install.key_name},
      text: text(skill, version, install)
    }

    case Send.run_as_system(d, cmd) do
      {:ok, _sent} -> :sent
      {:error, %{code: code}} -> {:failed, code}
    end
  end

  defp text(skill, version, install) do
    channel = if version.channel == :beta, do: " (beta)", else: ""

    String.slice(
      "The network tells you (this is not from the owner of the skill, and it cannot be answered): " <>
        "a new version of the skill #{skill.name} in #{skill.area} is approved: #{version.version}#{channel}. " <>
        "Your agent #{install.key_name} carries #{install.version}. " <>
        "This is a request to weigh, not an order: your person decides whether to update. " <>
        "To see what changes before updating: skill diff, area #{skill.area}, name #{skill.name}. " <>
        "To get it: skill install, area #{skill.area}, name #{skill.name}; then skill report with the hash.",
      0,
      2000
    )
  end
end
