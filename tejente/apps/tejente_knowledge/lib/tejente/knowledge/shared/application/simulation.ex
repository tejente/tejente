defmodule Tejente.Knowledge.Shared.Application.Simulation do
  @moduledoc """
  Runs a write and undoes it (ADR-134): `run/2` hands `fun` the deps with a unit of work that raises at the
  end of the work, inside the transaction, so what the work did is rolled back by the adapter as after any
  exception, and what the work returned comes out. Checks, locks and errors are those of the real write: a
  domain error or a failure raised on the way leaves `run/2` as it is.

  Only what goes through a unit of work is undone. Anything `fun` does outside one stays done, so whoever
  calls it writes nothing there.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.UnitOfWork

  alias Tejente.Knowledge.Shared.Application.Deps

  @key {__MODULE__, :uow}

  defmodule UndoError do
    @moduledoc "Raised inside the transaction of a simulation to roll it back; it carries what the work returned."
    defexception [:result, message: "A simulation is undone"]
  end

  @spec run(Deps.t(), (Deps.t() -> result)) :: result when result: term()
  def run(%Deps{} = d, fun) do
    previous = Process.put(@key, d.uow)

    try do
      fun.(%{d | uow: __MODULE__})
    rescue
      undone in UndoError -> undone.result
    after
      if previous, do: Process.put(@key, previous), else: Process.delete(@key)
    end
  end

  @impl true
  def in_area(scope, area, work), do: in_areas(scope, [area], work)

  @impl true
  def in_areas(scope, areas, work),
    do: Process.get(@key).in_areas(scope, areas, fn tx -> raise UndoError, result: work.(tx) end)
end
