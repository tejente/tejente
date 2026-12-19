defmodule Tejente.Knowledge.Test.LegacyPointer do
  @moduledoc """
  A claim of type `pointer` as the ones written before SPRINT-025, which `propose` no longer creates (PT26):
  proposed as a `fact` and then given its old type, system and locator in the store.
  """
  alias Tejente.Knowledge.Claims.Application.Propose

  def propose(d, actor, %{type: :pointer, pointer: pointer} = cmd) do
    {:ok, result} =
      Propose.run(d, actor, cmd |> Map.delete(:pointer) |> Map.put(:type, :new))

    case result do
      %{claim_id: id} -> turn(d, id, pointer)
      _ -> :ok
    end

    {:ok, result}
  end

  def propose(d, actor, cmd), do: Propose.run(d, actor, cmd)

  @doc "Gives the claim the old type and its `%{system, locator}`."
  def turn(d, id, pointer) do
    claim = d.claims.get(d.scope, id)

    d.uow.in_area(d.scope, claim.area, fn tx ->
      :ok = d.claims.save(tx, %{d.claims.get(tx, id) | type: :pointer, pointer: pointer})
    end)
  end
end
