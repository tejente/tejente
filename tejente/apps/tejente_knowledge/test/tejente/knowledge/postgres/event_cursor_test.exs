defmodule Tejente.Knowledge.Postgres.EventCursorTest do
  # The position of an event in the store is the cursor of MCP events (MC7).
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [event: 1]

  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    %{d: Postgres.world(areas: [], actors: []).d}
  end

  test "MC7 head is the position of the last event, and read_after pages from a position", %{d: d} do
    assert d.events.head(d.scope) == 0

    d.uow.in_area(
      d.scope,
      "regulations",
      &d.events.append(&1, Enum.map(1..5, fn n -> event("event_#{n}") end))
    )

    assert d.events.head(d.scope) == 5
    first = d.events.read_after(d.scope, 0, 2)
    assert Enum.map(first, & &1.seq) == [1, 2]

    assert Enum.map(d.events.read_after(d.scope, 2, 10), &{&1.seq, &1.event.id}) == [
             {3, "event_3"},
             {4, "event_4"},
             {5, "event_5"}
           ]

    assert d.events.read_after(d.scope, 5, 10) == []
  end
end
