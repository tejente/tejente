defmodule Tejente.Knowledge.ExternalSystems.Application.Get do
  @moduledoc "XS1, XS10: one system without its secrets, and its history, the latest first. `cmd`: `id`."
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      _ = Support.admin!(d, actor)
      system = Support.must(d, d.scope, cmd[:id])

      %{
        system: ExternalSystem.redact(system),
        history: d.external_systems.history(d.scope, system.id)
      }
    end)
  end
end
