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
      Support.transaction(d, &resend(d, &1, cmd))
    end)
  end

  defp resend(d, tx, cmd) do
    system = Support.must(d, tx, cmd[:id])
    delivery = is_binary(cmd[:delivery]) && d.deliveries.get(tx, cmd[:delivery])

    if !delivery or delivery.system_id != system.id,
      do: Context.fail!(:not_found, "Delivery not found")

    if not ExternalSystem.allows?(system, delivery.area),
      do: Context.fail!(:invalid_transition, "That system is not told of this area now")

    now = Context.now(d)

    # the lease of one that is out is not freed: another server would send it too
    if delivery.lease_until && DateTime.after?(delivery.lease_until, now),
      do: Context.fail!(:invalid_transition, "That notice is being sent now: try in a minute")

    again = Delivery.again(delivery, now)

    # the new code is the only one of that work (XP12); an old notice the case left behind ends nothing
    if Delivery.phase?(delivery) and still_held?(d, tx, delivery),
      do: :ok = d.deliveries.end_codes(tx, {:work, delivery.work_id}, now)

    :ok = d.deliveries.save(tx, again)
    %{delivery: again}
  end

  defp still_held?(d, tx, delivery),
    do:
      PhaseWork.held?(
        delivery,
        d.work.get(tx, delivery.work_id),
        d.cases.get(tx, delivery.case_id)
      )
end
