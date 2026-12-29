defmodule Tejente.Knowledge.ExternalSystems.Application.Resend do
  @moduledoc """
  XN12: queues a delivery again, under its id, with the case as it is when it is sent. `cmd`: `id` of the
  system and `delivery`. Refused when the system may not be told of the area of the case now.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.Support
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

    again = Delivery.again(delivery, Context.now(d))
    :ok = d.deliveries.save(tx, again)
    %{delivery: again}
  end
end
