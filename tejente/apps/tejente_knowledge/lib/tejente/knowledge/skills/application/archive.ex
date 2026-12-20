defmodule Tejente.Knowledge.Skills.Application.Archive do
  @moduledoc """
  skill archive (SK26): the owner of the area archives a whole skill. `cmd`: `request_id`, `id`, or `area` and
  `name`; `reason` (optional). Only who can approve in the area archives (the owner, or a delegate with that
  action); anyone else gets the permission error, and a skill of an area the actor does not see is `not_found`.

  Nothing is deleted: the versions, their history and what each agent carries stay. What changes is what the
  skill does. It is no longer offered (`list`, `install`), nothing new is published or approved on it, and it
  stops generating notices: the update handoffs, the reminders of its level and the notices to the owner. The
  reminders it had queued and not yet delivered are withdrawn, so no notice is left pointing at a skill that is
  not offered (a handoff already sent is a request the person had, and stays in their inbox). `reactivate`
  brings it back.

  Returns `{:ok, %{skill_id, name, area, archived: true, withdrawn}}`, `withdrawn` being the reminders taken
  back. Repeating the request answers the first answer; archiving what is archived is `invalid_transition`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.Skill

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> archive(d, actor_id, cmd) end)

  defp archive(d, actor_id, cmd) do
    key = Context.idempotency_key("skill_archive", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> archive_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp archive_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    skill = Support.visible_skill!(d, actor, cmd, d.scope)
    :ok = Support.govern!(d, actor, skill)
    ctx = Context.new(d, actor)

    archived =
      d.uow.in_area(d.scope, skill.area, fn tx ->
        current = d.skills.get(tx, skill.id)
        archived = Context.ok!(Skill.archive(current, actor.id, Context.now(d), cmd[:reason]))
        :ok = d.skills.save(tx, archived)

        area = Skill.public_area(skill)

        Context.emit(ctx, tx, "SkillArchived", "skill:#{skill.id}", area, %{
          skill: skill.name,
          reason: archived.archive_reason
        })

        archived
      end)

    result =
      Context.compact(%{
        skill_id: archived.id,
        name: archived.name,
        area: Skill.public_area(archived),
        archived: true,
        withdrawn: withdraw_reminders(d, archived)
      })

    d.uow.in_area(d.scope, skill.area, fn tx -> :ok = d.idempotency.save(tx, key, result) end)
    result
  end

  # The reminders of the follow-up that were queued and are not delivered yet: nobody should read «install this
  # skill» about a skill that is not offered any more. Taken back after the archive is committed.
  defp withdraw_reminders(d, skill) do
    stream = "skill:#{skill.id}"

    ids =
      for item <- d.outbox.pending(d.scope, 10_000),
          item.event.stream == stream and item.event.type == "SkillFollowUp",
          do: item.id

    if ids != [], do: :ok = d.outbox.mark_delivered(d.scope, ids)
    length(ids)
  end
end
