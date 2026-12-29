defmodule Tejente.Knowledge.ContractTest do
  # The store contract suite and the scenarios on the in-memory adapters.
  # The same suite runs on the Ecto adapters in B2.
  use ExUnit.Case, async: true
  use Tejente.Knowledge.Test.Contracts

  alias Tejente.Knowledge.Test.InMemory.Clock

  defp adapters do
    w = Tejente.Knowledge.Test.Fixture.setup(areas: [], actors: [])

    %{
      d: %{w.d | trays: Tejente.Knowledge.Test.InMemory.TrayStore},
      advance_days: &Clock.advance_days(w.env, &1)
    }
  end

  defp access_world, do: Tejente.Knowledge.Test.Contracts.AccessWorld.memory()

  defp scenario_stores, do: %{}

  test "PF28 gives nothing for a cached entry with no phrasing" do
    a = adapters()
    :ok = a.d.questions.save(a.d.scope, "claim_1", 1, [])

    assert a.d.questions.get_many(a.d.scope, [{"claim_1", 1}]) == %{}
  end
end
