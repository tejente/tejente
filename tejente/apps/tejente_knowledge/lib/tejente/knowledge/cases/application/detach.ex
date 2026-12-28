defmodule Tejente.Knowledge.Cases.Application.Detach do
  @moduledoc """
  workflow case-detach (WF74-WF76): takes one thing off an open case. `cmd`: `request_id`, `id` and `target`
  (`%{type, id}`). Who hung it, or who decides in the area, may. What does not hang, and what hangs but the
  actor does not see, answer the same `link_not_found`, before anything about who may. A merged entity is taken
  off by either id, with whatever hung of it; who did not hang all of that has to decide in the area.
  """
  alias Tejente.Knowledge.Cases.Application.{Hanging, Support}
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd) end)

  defp once(d, actor_id, cmd) do
    key = Context.idempotency_key("case_detach", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> detach(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp detach(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    target = target!(cmd[:target])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      # read again under the lock: a closing, a cancel or the same request may have got there first
      c = Support.visible!(d, actor, seen.id, tx)

      case d.idempotency.get(d.scope, key) do
        nil -> take_off(d, ctx, tx, c, target, key)
        previous -> previous
      end
    end)
  end

  defp take_off(d, ctx, tx, c, {type, id}, key) do
    actor = ctx.actor
    :ok = open!(c)
    {shown, hung} = hung!(d, actor, c, type, id)

    if not (Enum.all?(hung, &(Map.get(&1, :by) == actor.id)) or
              Support.owner?(d, actor, c.area)),
       do:
         Context.fail!(
           :forbidden,
           "Only who hung it or who decides in area #{c.area} takes it off case #{c.id}"
         )

    {:ok, c} =
      Case.detach(c, type, Enum.map(hung, & &1.id), shown, actor.id, Context.now(d))

    :ok = d.cases.save(tx, c)
    Support.emit(ctx, tx, "CaseDetached", c, %{type: type, target_id: shown})

    result = %{case_id: c.id, detached: true}
    :ok = d.idempotency.save(tx, key, result)
    result
  end

  defp open!(c) do
    case Case.ensure_open(c) do
      :ok -> :ok
      {:error, error} -> raise error
    end
  end

  # what hangs as the thing asked for, when the actor sees it: `{id it is shown by, attachments}`
  defp hung!(d, actor, c, type, id) do
    held = Enum.filter(c.attachments, &(&1.type == type))
    loaded = Hanging.load(d, [{type, id} | Enum.map(held, &{type, &1.id})])

    with {:ok, shown, _thing} <- Hanging.seen(d, actor, loaded, type, id),
         [_ | _] = hung <-
           Enum.filter(
             held,
             &match?({:ok, ^shown, _}, Hanging.seen(d, actor, loaded, type, &1.id))
           ) do
      {shown, hung}
    else
      _ -> Context.fail!(:link_not_found, "#{type} #{id} not found")
    end
  end

  defp target!(%{type: type, id: id}) when is_binary(id) do
    if type in Hanging.types(), do: {type, id}, else: target!(nil)
  end

  defp target!(_target),
    do:
      Context.fail!(
        :invalid_input,
        "target is a claim, a document, a pointer, a work, a gap or an entity, with its id"
      )
end
