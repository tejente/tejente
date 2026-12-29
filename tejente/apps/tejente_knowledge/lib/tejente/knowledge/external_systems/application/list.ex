defmodule Tejente.Knowledge.ExternalSystems.Application.List do
  @moduledoc "XS1: the systems of the network, without their secrets."
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, actor) do
    Context.run(fn ->
      _ = Support.admin!(d, actor)
      d.scope |> d.external_systems.list() |> Enum.map(&ExternalSystem.redact/1)
    end)
  end
end
