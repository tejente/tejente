defmodule Tejente.Knowledge.Test.SpyClaimStore do
  @moduledoc """
  The in-memory claim store noting which claims a read loads whole. The notes live in the process
  dictionary of the test; `loaded/0` answers them.
  """
  alias Tejente.Knowledge.Test.InMemory.ClaimStore

  def loaded, do: Process.get(__MODULE__, [])

  def get(r, id), do: note([id], fn -> ClaimStore.get(r, id) end)
  def get_many(r, ids), do: note(ids, fn -> ClaimStore.get_many(r, ids) end)
  defdelegate facets(r, ids), to: ClaimStore
  defdelegate list_rows(r, filter), to: ClaimStore

  def list(r, filter) do
    found = ClaimStore.list(r, filter)
    note(Enum.map(found, & &1.id), fn -> found end)
  end

  defdelegate count_by_area(r, states), to: ClaimStore
  defdelegate count_by_group(r, areas, by), to: ClaimStore
  defdelegate members(r, areas, tag, states), to: ClaimStore

  defp note(ids, fun) do
    Process.put(__MODULE__, loaded() ++ ids)
    fun.()
  end
end
