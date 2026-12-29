defmodule Tejente.Knowledge.ExternalSystems.Application.ConfirmPin do
  @moduledoc """
  XS4, XS5: with the right PIN, sends the test. `cmd`: `id` and `pin`. Without it nothing leaves:
  `:invalid_pin` whether it is wrong, expired, used, out of attempts or somebody else's. Returns what
  `RunTest` returns.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.{RunTest, Support}
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Shared.SixDigitCode

  def run(%Deps{} = d, actor, cmd) do
    # the failed attempt must be committed: the refusal is a value, not a raise
    case Context.run(fn -> confirm(d, actor, cmd) end) do
      {:ok, :ok} -> RunTest.run(d, actor, cmd)
      {:ok, :invalid_pin} -> {:error, DomainError.new(:invalid_pin, "The PIN is not valid")}
      error -> error
    end
  end

  defp confirm(d, actor, cmd) do
    admin = Support.admin!(d, actor)
    :ok = Context.writable!(d)

    Support.transaction(d, fn tx ->
      system = Support.must(d, tx, cmd[:id])

      if system.disabled or not ExternalSystem.needs_pin?(system),
        do: Context.fail!(:invalid_transition, "That system waits for no PIN")

      check(d, tx, system, admin, cmd[:pin])
    end)
  end

  defp check(d, tx, system, admin, given) do
    now = Context.now(d)

    with {:ok, pin} <-
           d.external_systems.claim_attempt(
             tx,
             system.id,
             admin.actor_id,
             now,
             SixDigitCode.max_attempts()
           ),
         true <- SixDigitCode.valid?(given, pin.salt, pin.pin_hash) do
      :ok = d.external_systems.use_pin(tx, pin.id, now)
      :ok = d.external_systems.update(tx, ExternalSystem.pin_confirmed(system, now))
    else
      _ -> :invalid_pin
    end
  end
end
