defmodule Tejente.Knowledge.Skills.Application.Setup do
  @moduledoc """
  skill setup (SS12, SS17, SS18): an agent that knows nothing gets the skill of the network. `cmd`: nothing, or
  `agent` (as `install`), or `declined: true`. `opts`: `key`, `key_id` of the calling agent.

  Without `declined` it is `Install` of the network skill (only the delivery is written) plus how to verify and
  `report` it and a line the person may add to `CLAUDE.md` / `AGENTS.md`: only text, Tejente installs nothing.
  With `declined: true` it records that this agent's person said no and returns no package.

  Returns `{:ok, %{skill_id, name, version, version_id, sha256, package, verify, report, suggested_line}}` or
  `{:ok, %{skill_id, name, declined: true}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.{Install, Support}
  alias Tejente.Knowledge.Skills.Domain.{NetworkSkill, Skill, SkillVersion}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> setup(d, actor_id, cmd, opts) end)

  defp setup(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    skill = skill!(d)

    if cmd[:declined] == true,
      do: decline(d, actor, skill, opts),
      else: deliver(d, actor_id, skill, cmd, opts)
  end

  defp skill!(d) do
    case d.skills.system(d.scope) do
      nil -> Context.fail!(:not_found, "This network has no network skill yet")
      skill -> if Skill.archived?(skill), do: Support.archived!(skill), else: skill
    end
  end

  defp deliver(d, actor_id, skill, cmd, opts) do
    install = Map.put(Map.take(cmd, [:agent]), :id, skill.id)
    installed = Context.ok!(Install.run(d, actor_id, install, opts))
    %{name: name, version: version, sha256: sha256} = installed

    Map.merge(
      Map.take(installed, [:skill_id, :name, :version, :version_id, :sha256, :package]),
      %{
        verify:
          "Ask your person before installing. Decode package.content (base64) into the SKILL.md of skill " <>
            "#{name} in your skills folder, check that its sha256 is #{sha256}, then call skill with the " <>
            "report below. If your person says no, call skill setup with declined: true.",
        report: %{action: "report", name: name, version: version, sha256: sha256},
        suggested_line:
          "At the start of every session, load the skill #{name} and follow it (add this line to CLAUDE.md " <>
            "or AGENTS.md only if your person agrees)."
      }
    )
  end

  defp decline(d, actor, skill, opts) do
    :ok = Context.writable!(d)
    agent = Support.agent(opts)
    offered = SkillVersion.latest_approved(d.skills.versions(d.scope, skill.id))

    d.uow.in_area(d.scope, skill.area, fn tx ->
      :ok =
        d.skills.save_refusal(tx, %{
          skill_id: skill.id,
          actor: actor.id,
          key_id: agent.id,
          core: (offered && offered.package[:core]) || NetworkSkill.core(),
          at: Context.now(d)
        })
    end)

    %{skill_id: skill.id, name: skill.name, declined: true}
  end
end
