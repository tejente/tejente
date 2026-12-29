defmodule Tejente.Knowledge.HandoffPagesTest do
  # PG1–PG3, PG5 (SPRINT-070): the pages of the inbox and the count of what waits.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Handoffs.Application.{Inbox, Reply, Send}
  alias Tejente.Knowledge.Pending.Application.PendingHandoffs
  alias Tejente.Knowledge.Test.InMemory.Clock

  @muse %{key: "muse", key_id: "k-muse"}
  @claude %{key: "claude-code", key_id: "k-claude"}

  defp world, do: Tejente.Knowledge.Test.Fixture.setup(config: %{handoff_per_hour: 1000})

  defp send!(w, text \\ "Please look.") do
    {:ok, %{handoff_id: id}} =
      Send.run(w.d, "pedro", %{request_id: req(), to: "ana", area: "projects", text: text}, @muse)

    id
  end

  defp inbox(w, cmd \\ %{}) do
    {:ok, result} = Inbox.run(w.d, "ana", cmd, @claude)
    result
  end

  defp ids(result), do: Enum.map(result.handoffs, & &1.handoff_id)

  test "PG1 PG2 PG3 the inbox takes up to 100, 20 by default, and walks them all" do
    w = world()
    sent = for n <- 1..101, do: send!(w, "Number #{n}")

    assert length(inbox(w).handoffs) == 20

    first = inbox(w, %{limit: 100})
    assert %{total: 101, next_cursor: cursor} = first
    assert length(first.handoffs) == 100

    rest = inbox(w, %{limit: 100, cursor: cursor})
    refute Map.has_key?(rest, :next_cursor)
    assert Enum.sort(ids(first) ++ ids(rest)) == Enum.sort(sent)

    for bad <- [0, 101] do
      assert {:error, %{code: :invalid_input, message: "limit must be between 1 and 100"}} =
               Inbox.run(w.d, "ana", %{limit: bad}, @claude)
    end

    assert {:error, %{code: :invalid_cursor}} = Inbox.run(w.d, "ana", %{cursor: "nope"}, @claude)
  end

  test "PG3 newest first, and one that gets a message between two pages is not repeated further down" do
    w = world()

    sent =
      for n <- 1..4 do
        Clock.advance_days(w.env, 1)
        send!(w, "Number #{n}")
      end

    [one, two, three, four] = sent
    first = inbox(w, %{limit: 2})
    assert ids(first) == [four, three]

    Clock.advance_days(w.env, 1)

    {:ok, _} =
      Reply.run(w.d, "pedro", %{request_id: req(), handoff_id: three, text: "And this"}, @muse)

    rest = inbox(w, %{limit: 2, cursor: first.next_cursor})
    assert ids(rest) == [two, one]
    assert ids(inbox(w, %{limit: 1})) == [three]
  end

  test "PG5 HO8 the count of what waits counts all of them" do
    w = world()
    for n <- 1..120, do: send!(w, "Number #{n}")

    assert {:ok, %{pending: 120}} = PendingHandoffs.run(w.d, "ana", %{}, @claude)
  end
end
