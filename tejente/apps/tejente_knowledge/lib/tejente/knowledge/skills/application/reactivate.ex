defmodule Tejente.Knowledge.Skills.Application.Reactivate do
  @moduledoc """
  skill reactivate (SK26): the owner of the area brings an archived skill back. `cmd`: `request_id`, `id`, or
  `area` and `name`. Only who can approve in the area; anyone else gets the permission error.

  The skill is offered again with its latest approved version, in `list` and `install`, and its agents are
  followed again: the update handoffs of the next approval, and the reminders of its level, which start over
  once per skill and version. The versions and the history were never touched. Reactivating what is not
  archived is `invalid_transition`; repeating the request answers the first answer.

  Returns `{:ok, %{skill_id, name, area, archived: false, offered}}`, `offered` being the latest approved
  version now offered, or `nil` when there is none.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> reactivate(d, actor_id, cmd) end)

  defp reactivate(d, actor_id, cmd) do
    key = Context.idempotency_key("skill_reactivate", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> reactivate_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp reactivate_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    skill = Support.visible_skill!(d, actor, cmd, d.scope)
    :ok = Support.govern!(d, actor, skill)
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, skill.area, fn tx ->
      current = d.skills.get(tx, skill.id)
      active = Context.ok!(Skill.reactivate(current, actor.id, Context.now(d)))
      :ok = d.skills.save(tx, active)
      offered = SkillVersion.latest_approved(d.skills.versions(tx, skill.id), :stable)

      area = Skill.public_area(skill)

      Context.emit(ctx, tx, "SkillReactivated", "skill:#{skill.id}", area, %{
        skill: skill.name,
        offered: offered && offered.version
      })

      result = %{
        skill_id: active.id,
        name: active.name,
        area: Skill.public_area(active),
        archived: false,
        offered: offered && Support.version_view(offered, active)
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end
