defmodule Tejente.Knowledge.Cases.Application.Attach do
  @moduledoc """
  workflow case-attach (WF19, WF69, WF70): hangs a claim, custody document, pointer, work, gap or entity from
  an open case. `cmd`: `request_id`, `id` and `target` (`%{type, id}`). Whoever writes in the area, who
  started the case and whoever has one of its works may; what they cannot see does not exist. A work that is a
  phase of the case is already in it, and a merged entity hangs as the one that survived (WF73).
  """
  alias Tejente.Knowledge.Cases.Application.{Hanging, Support}
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd) end)

  defp once(d, actor_id, cmd) do
    key = Context.idempotency_key("case_attach", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> attach(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp attach(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)
    :ok = may_attach!(d, actor, seen)
    {type, target} = target!(cmd[:target])
    _ = seen!(d, actor, type, target, [])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      c = Support.visible!(d, actor, seen.id, tx)
      held = for %{type: ^type, id: id} <- c.attachments, do: id
      {shown, thing, loaded} = seen!(d, actor, type, target, held)
      :ok = not_a_phase!(c, type, thing)

      same =
        Enum.filter(held, &match?({:ok, ^shown, _}, Hanging.seen(d, actor, loaded, type, &1)))

      {c, new?} =
        case Case.attach(c, type, shown, actor.id, Context.now(d), same) do
          {:ok, c, new?} -> {c, new?}
          {:error, error} -> raise error
        end

      if new? do
        :ok = d.cases.save(tx, c)
        Support.emit(ctx, tx, "CaseAttached", c, %{type: type, target_id: shown})
      end

      result = %{case_id: c.id, attached: new?}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp may_attach!(d, actor, c) do
    works = fn -> d.work.get_many(d.scope, Enum.map(c.steps, & &1.work_id)) end

    if c.author == actor.id or Context.level?(d, actor, c.area, :write) or
         Support.owner?(d, actor, c.area) or
         Enum.any?(works.(), &Work.assignee?(&1, actor.id)),
       do: :ok,
       else: Context.fail!(:forbidden, "#{actor.id} cannot hang things from case #{c.id}")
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

  # the target and what already hangs of its type, read together
  defp seen!(d, actor, type, id, held) do
    loaded = Hanging.load(d, Enum.map([id | held], &{type, &1}))

    case Hanging.seen(d, actor, loaded, type, id) do
      {:ok, shown, thing} -> {shown, thing, loaded}
      :error -> Context.fail!(:link_not_found, "#{type} #{id} not found")
    end
  end

  defp not_a_phase!(%Case{id: id}, :work, %Work{case_id: id} = work),
    do:
      Context.fail!(
        :invalid_input,
        "Work #{work.id} is a phase of this case: it is already in the case"
      )

  defp not_a_phase!(_case, _type, _thing), do: :ok
end
