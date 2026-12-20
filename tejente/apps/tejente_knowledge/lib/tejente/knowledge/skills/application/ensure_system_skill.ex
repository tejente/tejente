defmodule Tejente.Knowledge.Skills.Application.EnsureSystemSkill do
  @moduledoc """
  SS6–SS11 (ADR-084): the network has its skill, made of the core of this release and its house rules.
  Publishes an `approved` version only when the text differs, so it is safe to run again, and takes the
  lock of the network's skill so that two nodes publish one version. Only the system runs it.

  `input`: `actor` (`Actor.system()`), `network_name`, `network_url`, `description` (may be nil).
  A network that is not active is skipped. Returns `{:ok, %{published: false}}` or
  `{:ok, %{published: true, name, version, skill_id, version_id}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Domain.{NetworkSkill, Skill, SkillVersion}
  alias Tejente.Shared.Actor

  # as the handoffs the network sends by itself (SK32)
  @by "system"

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input), do: Context.run(fn -> ensure(d, input) end)

  defp ensure(d, input) do
    system!(input[:actor])

    if Context.writable?(d),
      do: d.uow.in_area(d.scope, Skill.network_area(), &publish(d, &1, input)),
      else: %{published: false}
  end

  defp system!(%Actor{kind: :system}), do: :ok
  defp system!(_actor), do: Context.fail!(:forbidden, "Only the system ensures the network skill")

  # read again with the lock held: another node may have published meanwhile
  defp publish(d, tx, input) do
    skill = d.skills.system(tx)

    cond do
      skill == nil ->
        store(d, tx, new_skill(d), [], input)

      Skill.archived?(skill) ->
        %{published: false}

      true ->
        store(d, tx, skill, d.skills.versions(tx, skill.id), input)
    end
  end

  defp store(d, tx, skill, versions, input) do
    render = %{
      name: skill.name,
      network_name: input.network_name,
      network_url: input.network_url,
      description: input[:description]
    }

    case NetworkSkill.plan(versions, render) do
      :keep -> %{published: false}
      {:publish, next} -> save(d, tx, skill, next)
    end
  end

  defp new_skill(d) do
    taken = for s <- d.skills.list(d.scope, %{areas: nil}), do: s.name

    Context.ok!(
      Skill.system(%{
        id: Context.next_id(d, "skill"),
        name: NetworkSkill.name(d.scope.network_id, taken),
        by: @by,
        at: Context.now(d)
      })
    )
  end

  defp save(d, tx, skill, next) do
    version =
      Context.ok!(
        SkillVersion.system_version(%{
          id: Context.next_id(d, "skillv"),
          skill_id: skill.id,
          version: next.version,
          notes: "Core #{NetworkSkill.core()}",
          text: next.text,
          core: NetworkSkill.core(),
          house_rules: next.house_rules,
          by: @by,
          at: Context.now(d)
        })
      )

    :ok = d.skills.save(tx, skill)
    :ok = d.skills.save_version(tx, version)

    ctx = Context.new(d, %{id: @by, kind: :agent, roles: []})

    Context.emit(ctx, tx, "SkillVersionApproved", "skill:#{skill.id}", nil, %{
      skill: skill.name,
      version: version.version,
      version_id: version.id,
      channel: version.channel
    })

    %{
      published: true,
      name: skill.name,
      version: version.version,
      skill_id: skill.id,
      version_id: version.id
    }
  end
end
