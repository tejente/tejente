defmodule Tejente.Knowledge.Skills.Application.Install do
  @moduledoc """
  skill install (SK13, SK15): the package of the version of a skill an agent may install, with the sha256 of
  its custody document. `cmd`: `id`, or `area` and `name`; `channel` (`stable` by default, `beta` only for who
  asks for it); `version` (optional: the greatest approved one of the channel when it is not given); `agent`
  (`%{kind, has}`: what the agent is and has, SK28; else what it declared before, else nothing). `opts`: `key`,
  `key_id` of the calling agent.

  A version that asks for something the agent does not have, or is for other kinds of agent, is not offered:
  with none that suits it the answer is `no_version_available` saying why, and naming one asks for
  `not_installable`. An archived skill (SK26) is not installed: `skill_archived`.

  Only an `approved` version is offered. A `pending`, `rejected` or `retired` one is refused saying which it
  is (to who cannot review a pending or rejected one, it does not exist), and a skill with nothing offerable
  answers `no_version_available`. A beta version named on the stable channel is refused, saying how to get it.

  Delivering is **not** installing: the delivery is noted in the record of the agent (not in a suspended network, which allows reads only), and only `report`, after
  the agent checked the hash, says it carries the version. Tejente installs nothing: the agent hands the
  package to its person. The package is read from the vault before the transaction that notes it (rule 8).

  Returns `{:ok, %{skill_id, name, area, version, version_id, channel, sha256, package}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillInstall, SkillVersion}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> install(d, actor_id, cmd, opts) end)

  defp install(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    skill = Support.active_skill!(d, actor, cmd, d.scope)
    channel = Support.channel!(cmd[:channel])
    versions = d.skills.versions(d.scope, skill.id)
    agent = Support.agent(opts)
    profile = Support.profile!(d, d.scope, skill, actor, agent, cmd[:agent])
    version = pick!(d, actor, skill, versions, cmd[:version], channel, profile)

    package = Support.package!(d, version)
    deliver(d, actor, skill, version, channel, agent, declared(cmd[:agent], profile))

    Context.compact(%{
      skill_id: skill.id,
      name: skill.name,
      area: Skill.public_area(skill),
      version: version.version,
      version_id: version.id,
      channel: version.channel,
      sha256: version.package.sha256,
      package: package
    })
  end

  defp pick!(_d, _actor, skill, versions, nil, channel, profile) do
    SkillVersion.latest_approved(versions, channel, profile) ||
      Context.fail!(
        :no_version_available,
        "Skill #{skill.name} has no approved version to install" <>
          cond do
            SkillVersion.latest_approved(versions, channel) != nil ->
              ", suited to this agent: " <> reason(versions, channel, profile)

            channel == :stable and SkillVersion.latest_approved(versions, :beta) ->
              " on the stable channel: ask for channel beta to get the beta one"

            true ->
              ""
          end
      )
  end

  defp pick!(d, actor, skill, versions, number, channel, profile) do
    version = Support.version!(versions, skill, number)
    offered_on? = channel == :beta or version.channel == :stable

    cond do
      version.state == :approved and offered_on? ->
        suited!(version, skill, profile)

      version.state == :approved ->
        Context.fail!(
          :not_installable,
          "Version #{number} of #{skill.name} is a beta version: ask for channel beta to install it"
        )

      Support.public?(version) or Support.reviewer?(d, actor, version) ->
        Context.fail!(
          :not_installable,
          "Version #{number} of #{skill.name} is #{version.state}: only an approved version is installed"
        )

      true ->
        Context.fail!(:not_found, "Skill #{skill.name} has no version #{number}")
    end
  end

  # a named version the agent cannot take is refused saying what is missing (SK28)
  defp suited!(version, skill, profile) do
    case SkillVersion.incompatibility(version, profile) do
      nil ->
        version

      why ->
        Context.fail!(
          :not_installable,
          "Version #{version.version} of #{skill.name} does not suit this agent: #{why}"
        )
    end
  end

  # why the greatest version of the channel is not for this agent
  defp reason(versions, channel, profile) do
    top = SkillVersion.latest_approved(versions, channel)
    "#{top.version}: #{SkillVersion.incompatibility(top, profile)}"
  end

  # a profile only goes to the record when the agent said it in this call
  defp declared(nil, _profile), do: nil
  defp declared(_given, profile), do: profile

  # the delivery is a line of the agent's record; it never counts as installed
  # a suspended network allows reads only: the package is still given, the note is not kept
  defp deliver(d, actor, skill, version, channel, agent, profile) do
    if Context.writable?(d), do: note_delivery(d, actor, skill, version, channel, agent, profile)
    :ok
  end

  defp note_delivery(d, actor, skill, version, channel, agent, profile) do
    d.uow.in_area(d.scope, skill.area, fn tx ->
      current = Support.install_of(d, tx, skill, actor, agent)
      delivered = SkillInstall.deliver(current, version, channel, Context.now(d))
      declared = SkillInstall.declare(delivered, profile)
      :ok = d.skills.save_install(tx, declared)

      if d.trays && declared.profile != current.profile,
        do: :ok = d.trays.note(tx, "SkillAgentDeclared")
    end)
  end
end
