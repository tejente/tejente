defmodule Tejente.Knowledge.Pointers.Application.Propose do
  @moduledoc """
  pointer create (PT1, PT6–PT9, PT12, PT14): proposes a pointer, an arrow to an entity the actor sees. It is born
  `proposed` with its first revision `pending` and does not exist for anybody but its author and who can approve in
  the area until the owner approves it with `decide`.

  `cmd`: `request_id`, `area`, `name`, `description`, `destination` (an entity id) and the instructions the kind of
  the destination needs: `mcp` (`%{name, source}`), `locator`, `tool`, `params`, `skill` (`%{area, name, channel}`),
  `procedure`, `access_note` and `contact`. `name`, `description`, `params`, `procedure` and `access_note` go through
  the forbidden data of the area; `contact` does not and is marked as personal data.

  Returns `{:ok, %{pointer_id, revision_id, state, area, name}}`; repeating the `request_id` answers the same and
  creates nothing.
  """
  alias Tejente.Knowledge.Pointers.Application.Support
  alias Tejente.Knowledge.Pointers.Domain.{Pointer, PointerRevision}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> propose(d, actor_id, cmd) end)

  defp propose(d, actor_id, cmd) do
    key = Context.idempotency_key("pointer_create", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> propose_new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp propose_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    area = Support.area!(d, actor, cmd[:area])
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :propose)
    destination = Support.destination!(d, actor, cmd[:destination], d.scope)
    at = Context.now(d)

    pointer =
      Context.ok!(
        Pointer.propose(%{
          id: Context.next_id(d, "pointer"),
          area: area.id,
          name: cmd[:name],
          description: cmd[:description],
          destination: destination.id,
          by: actor.id,
          at: at
        })
      )

    revision =
      Context.ok!(
        PointerRevision.propose(
          cmd
          |> Support.given()
          |> Map.merge(%{
            id: Context.next_id(d, "ptrr"),
            pointer_id: pointer.id,
            area: area.id,
            by: actor.id,
            at: at
          }),
          Support.profile(destination)
        )
      )

    :ok =
      Support.forbidden!(d, area, [
        pointer.name,
        pointer.description | PointerRevision.forbidden_texts(Map.from_struct(revision))
      ])

    :ok = Support.skill!(d, actor, revision.skill)
    ctx = Context.new(d, actor)

    # The area of the destination too, and the entity read again: deleting it purges what points at it, and a
    # pointer saved while that happens would keep what it carries (SPRINT-027).
    d.uow.in_areas(d.scope, Enum.uniq(Enum.sort([area.id, destination.area])), fn tx ->
      _ = Support.destination!(d, actor, destination.id, tx)
      :ok = d.pointers.save(tx, pointer)
      :ok = d.pointers.save_revision(tx, revision)

      ev =
        Context.emit(ctx, tx, "PointerProposed", "pointer:#{pointer.id}", area.id, %{
          name: pointer.name,
          destination: pointer.destination,
          revision_id: revision.id
        })

      Context.notify(
        ctx,
        tx,
        area.owner,
        ev,
        "New pointer to review in #{area.id}: #{pointer.name} (#{pointer.id})"
      )

      result = %{
        pointer_id: pointer.id,
        revision_id: revision.id,
        state: pointer.state,
        area: area.id,
        name: pointer.name
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end
