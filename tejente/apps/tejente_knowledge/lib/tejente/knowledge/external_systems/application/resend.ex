defmodule Tejente.Knowledge.ExternalSystems.Application.Resend do
  @moduledoc """
  XN12: queues a delivery again, under its id, with the case as it is when it is sent. `cmd`: `id` of the
  system and `delivery`. Refused when the system may not be told of the area of the case now, and while the
  delivery is being sent.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.{PhaseWork, Support}
  alias Tejente.Knowledge.ExternalSystems.Domain.{Delivery, ExternalSystem}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      _ = Support.admin!(d, actor)
      :ok = Context.writable!(d)
      # read first without a lock, to know which area and work to take before the notice
      seen = is_binary(cmd[:delivery]) && d.deliveries.get(d.scope, cmd[:delivery])

      if seen,
        do: Support.transaction(d, seen.area, &resend(d, &1, cmd, seen)),
        else: Support.transaction(d, &resend(d, &1, cmd, nil))
    end)
  end

  # Locks as who holds a work does: the area of the case, the work, the case and then the notice.
  defp resend(d, tx, cmd, seen) do
    system = Support.must(d, tx, cmd[:id])
    held = holding(d, tx, seen)
    # again, under its lock
    delivery = seen && d.deliveries.get(tx, seen.id)
    now = Context.now(d)
    :ok = sendable!(system, delivery, now)
    again = Delivery.again(delivery, now)

    # the new code is the only one of that work (XP12); an old notice the case left behind ends nothing
    if holds?(held, delivery),
      do: :ok = d.deliveries.end_codes(tx, {:work, delivery.work_id}, now)

    :ok = d.deliveries.save(tx, again)
    %{delivery: again}
  end

  # the work and the case of a phase notice, locked
  defp holding(d, tx, %Delivery{} = seen) do
    if Delivery.phase?(seen),
      do: {d.work.get(tx, seen.work_id), d.cases.get(tx, seen.case_id)}
  end

  defp holding(_d, _tx, _none), do: nil

  defp holds?({%{id: id} = work, c}, %Delivery{work_id: id} = delivery),
    do: PhaseWork.held?(delivery, work, c)

  defp holds?(_held, _delivery), do: false

  defp sendable!(system, delivery, now) do
    if !delivery or delivery.system_id != system.id,
      do: Context.fail!(:not_found, "Delivery not found")

    if not ExternalSystem.allows?(system, delivery.area),
      do: Context.fail!(:invalid_transition, "That system is not told of this area now")

    # the lease of one that is out is not freed: another server would send it too
    if delivery.lease_until && DateTime.after?(delivery.lease_until, now),
      do: Context.fail!(:invalid_transition, "That notice is being sent now: try in a minute")

    :ok
  end
end
