defmodule Tejente.Knowledge.ExternalSystems.Application.Deliveries do
  @moduledoc "XN12: the last deliveries of a system. `cmd`: `id`. Returns `%{deliveries}`."
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @shown 20

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      _ = Support.admin!(d, actor)
      system = Support.must(d, d.scope, cmd[:id])
      %{deliveries: d.deliveries.recent(d.scope, system.id, @shown)}
    end)
  end
end
