defmodule Tejente.Knowledge.ListEventsTest do
  # MCP events (MC7): what happened in a network after a cursor, for one kind and one target, only
  # what the caller can see, in a payload that carries no event data.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.History.Application.ListEvents

  defp world, do: Tejente.Knowledge.Test.Fixture.setup()

  defp list(w, who, cmd) do
    {:ok, r} = ListEvents.run(w.d, who, cmd)
    r
  end

  defp publish(w, text, extra \\ []) do
    {:ok, %{claim_id: id, status: :published}} =
      Propose.run(w.d, "marta", cmd([area: "projects", text: text] ++ extra))

    id
  end

  test "MC7 starts from now: no events, and the position to resume from" do
    w = world()
    publish(w, "A minute of the site visit.")

    assert %{events: [], cursor: cursor} =
             list(w, "pedro", %{kind: :change, target: %{area: "projects"}})

    assert is_integer(cursor) and cursor > 0
  end

  test "MC7 returns the events of the kind and target after the cursor, then nothing more" do
    w = world()
    %{cursor: cursor} = list(w, "pedro", %{kind: :change, target: %{area: "projects"}})
    id = publish(w, "A minute of the site visit.")

    result = list(w, "pedro", %{kind: :change, target: %{area: "projects"}, cursor: cursor})
    assert [%{type: "ClaimPublished", area: "projects", claim: ^id}] = result.events
    refute inspect(result) =~ "minute of the site"

    assert %{events: [], cursor: same} =
             list(w, "pedro", %{kind: :change, target: %{area: "projects"}, cursor: result.cursor})

    assert same == result.cursor
  end

  test "MC7 filters by claim and by kind" do
    w = world()
    %{cursor: cursor} = list(w, "pedro", %{kind: :change, target: %{area: "projects"}})
    a = publish(w, "First minute.")
    b = publish(w, "Second minute.")

    only_b = list(w, "pedro", %{kind: :change, target: %{claim: b}, cursor: cursor})
    assert Enum.map(only_b.events, & &1.claim) == [b]

    {:ok, _} =
      Dispute.run(w.d, "pedro", %{request_id: req(), id: a, type: :doubtful, reason: "?"})

    assert [%{type: "DisputeOpened"}] =
             list(w, "pedro", %{kind: :dispute, target: %{area: "projects"}, cursor: cursor}).events

    assert list(w, "pedro", %{kind: :expiry, target: %{area: "projects"}, cursor: cursor}).events ==
             []
  end

  test "MC7 shows only what the caller can see, and moves the cursor past the rest" do
    w = world()
    %{cursor: cursor} = list(w, "pedro", %{kind: :change, target: %{area: "projects"}})
    hidden = publish(w, "Bid ceiling is 1.2 million.", visibility: "role:partner")

    assert %{events: [], cursor: next} =
             list(w, "pedro", %{kind: :change, target: %{area: "projects"}, cursor: cursor})

    assert next > cursor

    assert [%{claim: ^hidden}] =
             list(w, "marta", %{kind: :change, target: %{area: "projects"}, cursor: cursor}).events
  end

  test "MC7 reads in pages" do
    w = world()
    %{cursor: cursor} = list(w, "pedro", %{kind: :change, target: %{area: "projects"}})
    for n <- 1..5, do: publish(w, "Minute number #{n}.")

    first =
      list(w, "pedro", %{kind: :change, target: %{area: "projects"}, cursor: cursor, limit: 2})

    assert length(first.events) == 2

    rest =
      list(w, "pedro", %{
        kind: :change,
        target: %{area: "projects"},
        cursor: first.cursor,
        limit: 10
      })

    assert length(rest.events) == 3
  end

  test "MC34 says more may wait when it stopped at its limit, and not when it read everything" do
    w = world()
    target = %{area: "projects"}
    %{cursor: cursor, has_more: false} = list(w, "pedro", %{kind: :change, target: target})
    for n <- 1..3, do: publish(w, "Minute number #{n}.")

    assert %{events: [_, _], has_more: true} =
             first =
             list(w, "pedro", %{kind: :change, target: target, cursor: cursor, limit: 2})

    assert %{events: [_], has_more: false} =
             list(w, "pedro", %{kind: :change, target: target, cursor: first.cursor, limit: 2})

    assert %{events: [_, _, _], has_more: false} =
             list(w, "pedro", %{kind: :change, target: target, cursor: cursor, limit: 3})
  end

  test "MC34 says more may wait when it stopped at its scan, even with nothing to show" do
    w = world()
    target = %{area: "projects"}
    %{cursor: cursor} = list(w, "pedro", %{kind: :change, target: target})
    hidden = publish(w, "Bid ceiling is 1.2 million.", visibility: "role:partner")

    # one row more than a scan: 501 real proposals took over a minute on a busy CI
    [event | _] = w.d.events.read(w.d.scope, %{stream: "claim:" <> hidden})
    more = for n <- 1..500, do: %{event | id: "#{event.id}_#{n}"}
    :ok = w.d.uow.in_area(w.d.scope, "projects", &w.d.events.append(&1, more))

    assert %{events: [], has_more: true} =
             first = list(w, "pedro", %{kind: :change, target: target, cursor: cursor})

    assert %{events: [], has_more: false} =
             list(w, "pedro", %{kind: :change, target: target, cursor: first.cursor})
  end

  test "MC7 refuses a target that is not a claim or an area, and an unknown actor" do
    w = world()

    assert {:error, %{code: :invalid_target}} =
             ListEvents.run(w.d, "pedro", %{kind: :change, target: %{query: "x"}})

    assert {:error, %{code: :unknown_actor}} =
             ListEvents.run(w.d, "nobody", %{kind: :change, target: %{area: "projects"}})
  end
end
