defmodule Tejente.Knowledge.Cases.Application.Attach do
  @moduledoc """
  workflow case-attach (WF19): hangs a claim, custody document or pointer from an open case. `cmd`:
  `request_id`, `id` and `target` (`%{type: :claim | :document | :pointer, id}`). Whoever writes in the area, who
  started the case and whoever has one of its works may; what they cannot see does not exist.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @types [:claim, :document, :pointer]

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
    {type, target} = target!(d, actor, cmd[:target])
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      c = Support.visible!(d, actor, seen.id, tx)

      {c, new?} =
        case Case.attach(c, type, target, actor.id, Context.now(d)) do
          {:ok, c, new?} -> {c, new?}
          {:error, error} -> raise error
        end

      if new? do
        :ok = d.cases.save(tx, c)
        Support.emit(ctx, tx, "CaseAttached", c, %{type: type, target_id: target})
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

  defp target!(d, actor, %{type: type, id: id}) when type in @types and is_binary(id) do
    if Support.sees?(d, actor, type, id),
      do: {type, id},
      else: Context.fail!(:link_not_found, "#{type} #{id} not found")
  end

  defp target!(_d, _actor, _target),
    do: Context.fail!(:invalid_input, "target is a claim, a document or a pointer, with its id")
end
