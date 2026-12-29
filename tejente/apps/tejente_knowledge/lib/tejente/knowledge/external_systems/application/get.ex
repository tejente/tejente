defmodule Tejente.Knowledge.ExternalSystems.Application.Get do
  @moduledoc """
  XS1, XS10: one system without its secrets, its history, the latest first, and whether a PIN sent to who looks
  can still be used. `cmd`: `id`.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Shared.SixDigitCode

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      admin = Support.admin!(d, actor)
      system = Support.must(d, d.scope, cmd[:id])

      %{
        system: ExternalSystem.redact(system),
        history: d.external_systems.history(d.scope, system.id),
        pin_waiting?:
          d.external_systems.live_pin?(
            d.scope,
            system.id,
            admin.actor_id,
            Context.now(d),
            SixDigitCode.max_attempts()
          )
      }
    end)
  end
end
