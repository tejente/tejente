defmodule Tejente.Knowledge.Workflows.Application.Systems do
  @moduledoc """
  workflow systems (XN3, ADR-142): the external systems a workflow of `area` may tell, by id and name only.
  The address of a system reaches nobody but its administrators.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Application.Support

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do:
      Context.run(fn ->
        actor = Context.resolve!(d, actor_id)
        area = Support.area!(d, actor, cmd[:area])
        %{systems: Enum.map(Support.available_systems(d, area.id), &Map.take(&1, [:id, :name]))}
      end)
end
