defmodule Tejente.Knowledge.Skills.Application.Retire do
  @moduledoc """
  skill retire (SK17): the owner of the area retires an approved version. `cmd`: `request_id`, `id`, or `area`
  and `name`; `version`; `reason` (required). Only who can approve in the area retires.

  Nothing is deleted: the version stays in the history as `retired` with who, when and why, and its number
  stays spent. The catalog offers again the greatest approved version that is left. With none, the skill has
  no version to offer: the answer says so (`offered: nil` and a `message`), and so does the notice.

  Each person who carried the retired version gets **one** notice, naming their agents and what is offered
  now, however many agents they run. Repeating the request answers the first answer.

  Returns `{:ok, %{skill_id, name, version, state, offered, carrying, notified, message}}`: `carrying` the
  agents that run the retired version and `notified` the people told.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> retire(d, actor_id, cmd) end)

  defp retire(d, actor_id, cmd) do
    key = Context.idempotency_key("skill_retire", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> retire_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp retire_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    skill = Support.visible_skill!(d, actor, cmd, d.scope)
    :ok = Support.govern!(d, actor, skill)
    if Skill.archived?(skill), do: Support.archived!(skill)
    chosen = Support.version!(d.skills.versions(d.scope, skill.id), skill, cmd[:version])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, skill.area, fn tx ->
      current = d.skills.get_version(tx, chosen.id)
      retired = Context.ok!(SkillVersion.retire(current, actor.id, Context.now(d), cmd[:reason]))
      :ok = d.skills.save_version(tx, retired)

      versions = d.skills.versions(tx, skill.id)
      offered = SkillVersion.latest_approved(versions, :stable)
      carrying = Enum.filter(d.skills.installs(tx, skill.id), &(&1.version_id == retired.id))

      area = Skill.public_area(skill)

      ev =
        Context.emit(ctx, tx, "SkillVersionRetired", "skill:#{skill.id}", area, %{
          skill: skill.name,
          version: retired.version,
          version_id: retired.id,
          reason: retired.reason,
          offered: offered && offered.version,
          carrying: length(carrying)
        })

      notified = notify(ctx, tx, skill, retired, offered, carrying, ev)

      result =
        %{
          skill_id: skill.id,
          name: skill.name,
          version: retired.version,
          state: retired.state,
          offered: offered && Support.version_view(offered, skill),
          carrying: length(carrying),
          notified: notified
        }
        |> Map.merge(if offered == nil, do: %{message: no_version(skill)}, else: %{})

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp no_version(skill),
    do:
      "Skill #{skill.name} has no approved version left: nothing is offered to install until a new one is approved"

  # one notice per person, naming their agents: never one per agent
  defp notify(ctx, tx, skill, retired, offered, carrying, ev) do
    carrying
    |> Enum.group_by(& &1.actor)
    |> Enum.map(fn {person, installs} ->
      agents = installs |> Enum.map(& &1.key_name) |> Enum.uniq() |> Enum.join(", ")

      Context.notify(
        ctx,
        tx,
        person,
        ev,
        "Skill #{skill.name} #{retired.version} was retired (#{retired.reason}). " <>
          "Your agents on it: #{agents}. " <>
          if(offered,
            do: "Version #{offered.version} is offered now: ask your agent to install it.",
            else: "No approved version is left to go back to."
          )
      )

      person
    end)
    |> Enum.sort()
  end
end
