defmodule Tejente.Knowledge.ExternalSystems.Application.Enable do
  @moduledoc """
  XS7: enables a disabled system and sends the test; until a 200 nothing else is sent to it. When what it holds
  was never confirmed by PIN, no test leaves. `cmd`: `id`. Returns `%{system, outcome}`, `outcome` nil when the
  PIN is still needed.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.{RunTest, Support}
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, actor, cmd) do
    with {:ok, system} <- Context.run(fn -> enable(d, actor, cmd) end) do
      if ExternalSystem.needs_pin?(system),
        do: {:ok, %{system: ExternalSystem.redact(system), outcome: nil}},
        else: RunTest.run(d, actor, cmd)
    end
  end

  defp enable(d, actor, cmd) do
    admin = Support.admin!(d, actor)
    :ok = Context.writable!(d)

    Support.transaction(d, fn tx ->
      system = Support.must(d, tx, cmd[:id])

      if not system.disabled,
        do: Context.fail!(:invalid_transition, "That system is not disabled")

      # enabling moves what was confirmed back to be tested, which needs it read
      if Endpoint.unreadable?(ExternalSystem.current(system)),
        do: Context.fail!(:unreadable, "The address cannot be read: write it again")

      enabled = ExternalSystem.enable(system, Context.now(d))
      :ok = d.external_systems.update(tx, enabled)

      # an event that crossed with the disabling may have queued one: nothing old is sent from here on
      :ok = d.deliveries.drop_waiting(tx, enabled.id, :none, :disabled, Context.now(d))
      :ok = Support.log(d, tx, enabled, :enabled, admin.actor_id)
      enabled
    end)
  end
end
