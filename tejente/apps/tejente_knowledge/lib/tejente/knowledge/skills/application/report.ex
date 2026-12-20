defmodule Tejente.Knowledge.Skills.Application.Report do
  @moduledoc """
  skill report (SK14, SK16): the agent says which version of a skill it carries. `cmd`: `id`, or `area` and
  `name`; `version`; `sha256`, the hash of the package it received, which must be the one custody keeps (else
  `hash_mismatch` and nothing is stored); `channel` (`stable` by default, `beta`); `trial: true` for a version
  it downloaded to review it; `agent` (`%{kind, has}`), what the agent is and has (SK28): it is kept, so a
  version it cannot take is never counted as a delay. `opts`: `key`, `key_id` of the calling agent: the agent is the member plus its key.

  A trial is kept apart: it is not an installation and it is not a delay. Only an approved or retired version
  can be reported as installed. Repeating a report changes nothing and writes nothing.

  Reporting the network skill as installed also removes this agent's refusal of it (SS20): it has the skill.

  Returns `{:ok, %{skill_id, name, version, state, behind, offered}}`, `state` being `installed`, `trial` or
  `unchanged`, `behind` whether the agent carries less than its channel offers and `offered` that version.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.{AgentProfile, Skill, SkillInstall, Tracking}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> report(d, actor_id, cmd, opts) end)

  defp report(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    skill = Support.active_skill!(d, actor, cmd, d.scope)
    channel = Support.channel!(cmd[:channel])
    trial? = cmd[:trial] == true
    versions = d.skills.versions(d.scope, skill.id)
    version = known!(d, actor, skill, versions, cmd[:version])
    :ok = hash!(version, cmd[:sha256], trial?)
    ctx = Context.new(d, actor)
    agent = Support.agent(opts)
    declared = declared!(cmd[:agent])

    {state, install} =
      d.uow.in_area(d.scope, skill.area, fn tx ->
        current = Support.install_of(d, tx, skill, actor, agent)
        {state, applied} = apply_report(d, current, version, channel, trial?)
        updated = SkillInstall.declare(applied, declared)

        if state != :unchanged or updated.profile != current.profile,
          do: :ok = d.skills.save_install(tx, updated)

        # no domain event tells what the agent says it is, which changes what it is offered (PN20)
        if d.trays && updated.profile != current.profile,
          do: :ok = d.trays.note(tx, "SkillAgentDeclared")

        if state != :unchanged, do: event(ctx, tx, skill, version, updated, state, channel)
        if not trial?, do: :ok = accepted(d, tx, skill, actor, agent)
        {state, updated}
      end)

    offered = Tracking.offered(versions, install)

    Context.compact(%{
      skill_id: skill.id,
      name: skill.name,
      version: version.version,
      state: state,
      behind: Tracking.standing(install, versions) in [:behind, :retired],
      offered: offered && Support.version_view(offered, skill)
    })
  end

  # the no to the network skill is over once the agent says it carries it (SS20)
  defp accepted(d, tx, skill, actor, agent) do
    if Skill.system?(skill) and d.skills.get_refusal(tx, skill.id, actor.id, agent.id),
      do: d.skills.delete_refusal(tx, skill.id, actor.id, agent.id),
      else: :ok
  end

  defp declared!(nil), do: nil
  defp declared!(given), do: Context.ok!(AgentProfile.parse(given))

  # What the actor knows of the skill: an approved or retired version, or one they review.
  defp known!(d, actor, skill, versions, number) do
    version = Support.version!(versions, skill, number)

    if Support.public?(version) or Support.reviewer?(d, actor, version),
      do: version,
      else: Context.fail!(:not_found, "Skill #{skill.name} has no version #{number}")
  end

  # the hash proves the agent received what custody holds; a trial may leave it out, not get it wrong
  defp hash!(version, given, trial?) do
    cond do
      is_nil(given) and trial? ->
        :ok

      given == version.package.sha256 ->
        :ok

      true ->
        Context.fail!(
          :hash_mismatch,
          "The sha256 does not match the package of version #{version.version}: " <>
            "send the hash of the package you received (#{version.package.sha256})"
        )
    end
  end

  defp apply_report(d, install, version, _channel, true),
    do: {:trial, SkillInstall.report_trial(install, version, Context.now(d))}

  defp apply_report(d, install, version, channel, false) do
    case SkillInstall.report(install, version, channel, Context.now(d)) do
      {:ok, updated, true} -> {:installed, updated}
      {:ok, updated, false} -> {:unchanged, updated}
      {:error, error} -> raise error
    end
  end

  defp event(ctx, tx, skill, version, install, state, channel) do
    type = if state == :trial, do: "SkillTrialReported", else: "SkillInstalled"

    Context.emit(ctx, tx, type, "skill:#{skill.id}", Skill.public_area(skill), %{
      skill: skill.name,
      version: version.version,
      version_id: version.id,
      agent: install.key_name,
      agent_id: install.key_id,
      channel: channel
    })
  end
end
