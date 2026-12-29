defmodule Tejente.Knowledge.Test.CountingWorkStore do
  @moduledoc """
  The in-memory work store noting each read of works by id. The notes live in the process dictionary of
  the test; `reads/0` answers them, one list of ids for each read. A read of no ids is no query.
  """
  alias Tejente.Knowledge.Test.InMemory.WorkStore

  def reads, do: Process.get(__MODULE__, [])

  def reset, do: Process.delete(__MODULE__)

  def get(r, id), do: note([id], fn -> WorkStore.get(r, id) end)
  def get_many(r, ids), do: note(ids, fn -> WorkStore.get_many(r, ids) end)
  defdelegate list(r, filter), to: WorkStore
  defdelegate count_by_area(r, areas, states), to: WorkStore
  defdelegate save(tx, work), to: WorkStore

  defp note([], fun), do: fun.()

  defp note(ids, fun) do
    Process.put(__MODULE__, reads() ++ [ids])
    fun.()
  end
end
