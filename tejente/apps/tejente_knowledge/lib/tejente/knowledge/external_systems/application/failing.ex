defmodule Tejente.Knowledge.ExternalSystems.Application.Failing do
  @moduledoc "XN12: the systems whose last answered attempt failed. Returns `%{failing}`, a set of ids."
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, actor, _cmd) do
    Context.run(fn ->
      _ = Support.admin!(d, actor)
      %{failing: MapSet.new(d.deliveries.failing(d.scope))}
    end)
  end
end
