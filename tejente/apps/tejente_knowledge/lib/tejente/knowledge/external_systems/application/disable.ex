defmodule Tejente.Knowledge.ExternalSystems.Application.Disable do
  @moduledoc "XS7: nothing is sent to the system any more. `cmd`: `id`. Returns `%{system}`."
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      admin = Support.admin!(d, actor)
      :ok = Context.writable!(d)

      Support.transaction(d, &disable(d, &1, admin, cmd[:id]))
    end)
  end

  defp disable(d, tx, admin, id) do
    system = Support.must(d, tx, id)

    if system.disabled,
      do: Context.fail!(:invalid_transition, "That system is already disabled")

    disabled = ExternalSystem.disable(system)
    :ok = d.external_systems.update(tx, disabled)
    :ok = d.external_systems.retire_pins(tx, system.id, Context.now(d))
    # XN10: what waited is not sent, also when it is enabled again before the sender runs
    :ok = d.deliveries.drop_waiting(tx, system.id, :none, :disabled, Context.now(d))
    # ADR-143: the links it got end with it, also if it is enabled again
    :ok = d.deliveries.end_codes(tx, {:system, system.id, :none}, Context.now(d))
    :ok = Support.log(d, tx, disabled, :disabled, admin.actor_id)
    %{system: ExternalSystem.redact(disabled)}
  end
end
