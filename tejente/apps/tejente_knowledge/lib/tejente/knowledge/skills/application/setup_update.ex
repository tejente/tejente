defmodule Tejente.Knowledge.Skills.Application.SetupUpdate do
  @moduledoc """
  skill setup-update (SS13–SS17, ADR-085): an admin of the network changes its house rules, the instructions to
  every agent. Publishes an `approved` patch version with the same core, with no second approval; `retire`
  takes it back. `cmd`: `request_id`, `house_rules` (empty removes them), `confirm` (must be `true`). `opts`:
  `network_name`, `network_url`, `description` (what the text is rendered with) and `key`, `key_id`.

  Only an administrator (the membership flag) runs it; the edge also asks for `knowledge.skill.govern`.
  The rules are checked against the forbidden data of every area, because every agent reads them, and
  against secrets.

  Returns `{:ok, %{skill_id, name, version, version_id, sha256, published}}`, `published: false` when the rules
  are the ones offered.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.{HouseRules, NetworkSkill, Skill, SkillVersion}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts),
    do: Context.run(fn -> update(d, actor_id, cmd, opts) end)

  defp update(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("skill_setup_update", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> update_new(d, actor_id, cmd, opts, key)
      previous -> previous
    end
  end

  defp update_new(d, actor_id, cmd, opts, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    admin!(actor)
    confirmed!(cmd[:confirm])
    skill = skill!(d)
    rules = rules!(d, cmd[:house_rules])
    ctx = Context.new(d, actor)

    # read again under the lock of the skill: a boot may be publishing a new core
    d.uow.in_area(d.scope, skill.area, fn tx ->
      versions = d.skills.versions(tx, skill.id)

      render =
        opts
        |> Map.take([:network_name, :network_url, :description])
        |> Map.put(:name, skill.name)

      result =
        case NetworkSkill.amend(versions, render, rules) do
          :keep -> shown(skill, SkillVersion.latest_approved(versions), false)
          {:publish, next} -> shown(skill, save(ctx, tx, skill, next, opts), true)
          {:error, why} -> refuse!(why)
        end

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp admin!(actor) do
    if not Support.admin?(actor),
      do:
        Context.fail!(:forbidden, "Only an administrator of the network changes its house rules")
  end

  defp confirmed!(true), do: :ok

  defp confirmed!(_other) do
    Context.fail!(
      :confirmation_required,
      "setup-update needs confirm: true. The house rules are instructions to every agent of the network: " <>
        "show your person the exact text and ask them first"
    )
  end

  defp skill!(d) do
    case d.skills.system(d.scope) do
      nil -> Context.fail!(:not_found, "This network has no network skill yet")
      skill -> if Skill.archived?(skill), do: Support.archived!(skill), else: skill
    end
  end

  defp rules!(d, rules) do
    with {:error, error} <- HouseRules.check(rules), do: raise(error)
    forbidden = d.scope |> d.areas.tree(nil) |> Enum.flat_map(& &1.policy.forbidden_data)

    case d.forbidden.detect(rules, Enum.uniq(forbidden)) do
      [] ->
        rules

      [f | _] ->
        Context.fail!(
          :forbidden_data,
          "Forbidden data (#{f.rule}): the house rules reach every agent, take it out"
        )
    end
  end

  defp refuse!(:no_version),
    do:
      Context.fail!(
        :no_version_available,
        "The network skill has no approved version to take the core from"
      )

  defp refuse!(:other_core),
    do:
      Context.fail!(
        :invalid_transition,
        "The offered version has another core than this server's: change the house rules once the " <>
          "server offers its own"
      )

  defp save(ctx, tx, skill, next, opts) do
    d = ctx.deps
    agent = Support.agent(opts)

    version =
      Context.ok!(
        SkillVersion.system_version(%{
          id: Context.next_id(d, "skillv"),
          skill_id: skill.id,
          version: next.version,
          notes: "House rules changed with key #{agent.name} (#{agent.id})",
          text: next.text,
          core: NetworkSkill.core(),
          house_rules: next.house_rules,
          rules_change: next.rules_change,
          by: ctx.actor.id,
          at: Context.now(d)
        })
      )

    :ok = d.skills.save_version(tx, version)

    Context.emit(ctx, tx, "SkillVersionApproved", "skill:#{skill.id}", nil, %{
      skill: skill.name,
      version: version.version,
      version_id: version.id,
      channel: version.channel,
      key: agent.name,
      key_id: agent.id
    })

    version
  end

  defp shown(skill, version, published?) do
    %{
      skill_id: skill.id,
      name: skill.name,
      version: version.version,
      version_id: version.id,
      sha256: version.package.sha256,
      published: published?
    }
  end
end
