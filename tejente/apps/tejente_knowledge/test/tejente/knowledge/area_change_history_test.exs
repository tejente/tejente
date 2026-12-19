defmodule Tejente.Knowledge.AreaChangeHistoryTest do
  # AR3: an area change of the network admin enters the area's history, and touches nothing published.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.History.Application.History
  alias Tejente.Knowledge.History.Infrastructure.AreasChangedSubscriber
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.NetworksContracts.AreasChanged

  test "AR3 the change is in the history of the area, readable, and published claims are untouched" do
    w = Fixture.setup()
    claim = active_claim(w, area: "projects", text: "The Benimaclet site opens at 7:30.")

    event = %AreasChanged{
      network_id: Fixture.network(),
      area_id: "projects",
      change: "updated",
      actor_id: "ana"
    }

    assert :ok = AreasChangedSubscriber.handle(event, w.d)

    {:ok, %{entries: entries}} = History.run(w.d, "marta", %{area: "projects"})

    assert %{
             summary: "area rules changed by ana (they apply from now on)",
             stream: "area:projects"
           } = List.last(entries)

    assert %{state: :active} = claim(w, claim)
  end

  test "AR3 created and retired changes have their own line" do
    w = Fixture.setup()

    for change <- ~w(created retired) do
      :ok =
        AreasChangedSubscriber.handle(
          %AreasChanged{
            network_id: Fixture.network(),
            area_id: "projects",
            change: change,
            actor_id: "ana"
          },
          w.d
        )
    end

    {:ok, %{entries: entries}} = History.run(w.d, "marta", %{area: "projects"})
    assert Enum.map(entries, & &1.summary) == ["area created by ana", "area retired by ana"]
  end
end
