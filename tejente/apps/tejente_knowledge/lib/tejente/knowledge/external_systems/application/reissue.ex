defmodule Tejente.Knowledge.ExternalSystems.Application.Reissue do
  @moduledoc """
  workflow case-resend (XP12, ADR-143): who decides in the area asks the system of the phase of a case again.
  `cmd`: `request_id` and `id` of the case. The notice goes again with a new code and the earlier ones end.
  Returns `{:ok, %{case_id, work_id, phase}}`; refused when the work of the case is not with a system, when
  that system may not be told of the area now, and while the notice is being sent.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.ExternalSystems.Domain.{Delivery, ExternalSystem}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd) end)

  defp once(d, actor_id, cmd) do
    key = Context.idempotency_key("case_resend", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> ask_again(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp ask_again(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    seen = Support.visible!(d, actor, cmd[:id], d.scope)
    area = Context.must_area(d, seen.area)
    :ok = Context.writable_area!(d, area)

    if not Support.owner?(d, actor, area.id),
      do:
        Context.fail!(:forbidden, "Only who decides in area #{area.id} asks a system of it again")

    d.uow.in_area(d.scope, area.id, fn tx ->
      c = Support.visible!(d, actor, seen.id, tx)
      d.idempotency.get(d.scope, key) || again(d, tx, c, key)
    end)
  end

  defp again(d, tx, c, key) do
    work = system_work!(d, tx, c)
    system = d.external_systems.get(tx, work.system)

    if is_nil(system) or ExternalSystem.in_use(system) == nil or
         not ExternalSystem.allows?(system, c.area),
       do: Context.fail!(:invalid_transition, "That system is not told of this area now")

    now = Context.now(d)
    last = d.deliveries.of_work(tx, work.id)

    # the lease of one that is out is not freed: another server would send it too
    if last && last.lease_until && DateTime.after?(last.lease_until, now),
      do: Context.fail!(:invalid_transition, "That notice is being sent now: try in a minute")

    :ok = d.deliveries.end_codes(tx, {:work, work.id}, now)
    :ok = queue(d, tx, c, work, last, now)

    result = %{case_id: c.id, work_id: work.id, phase: work.phase}
    :ok = d.idempotency.save(tx, key, result)
    result
  end

  defp system_work!(d, tx, c) do
    work =
      c.state == :open and
        Enum.find_value(c.steps, fn %{work_id: id} ->
          is_binary(id) and Case.current?(c, id) and d.work.get(tx, id)
        end)

    case work do
      %Work{system: system, assignees: []} when is_binary(system) ->
        if Work.open?(work), do: work, else: not_with_a_system!()

      _ ->
        not_with_a_system!()
    end
  end

  defp not_with_a_system!,
    do:
      Context.fail!(
        :invalid_transition,
        "The work of this case is not with an external system now"
      )

  # the notice kept in the log goes again; one the log forgot is queued as new
  defp queue(d, tx, _c, work, %Delivery{system_id: system, visit: visit} = last, now)
       when system == work.system and visit == work.visit,
       do: d.deliveries.save(tx, Delivery.again(last, now))

  defp queue(d, tx, c, work, _last, now) do
    id = d.ids.next(d.scope, "msg")

    d.deliveries.enqueue(
      tx,
      Delivery.new(%{
        id: id,
        system_id: work.system,
        case_id: c.id,
        area: c.area,
        event_id: "resend:" <> id,
        event: "work.assigned",
        stream: "work:" <> work.id,
        number: d.deliveries.next_number(tx, c.id),
        work_id: work.id,
        visit: work.visit,
        at: now
      })
    )
  end
end
