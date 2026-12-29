defmodule Tejente.Knowledge.HandoffsSupersedeTest do
  # HO10..HO16 (ADR-070): the sender replaces a handoff nobody has taken yet.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Inbox, Reply, Send}
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.History.Application.{History, ListActivity}
  alias Tejente.Knowledge.Pending.Application.PendingHandoffs
  alias Tejente.Knowledge.Shared.Infrastructure.Codec

  @muse %{key: "muse", key_id: "k-muse"}
  @claude %{key: "claude-code", key_id: "k-claude"}

  defp send_handoff(w, from, fields \\ [], opts \\ @muse) do
    cmd =
      Map.merge(
        %{request_id: req(), to: "ana", area: "projects", text: "Please look."},
        Map.new(fields)
      )

    Send.run(w.d, from, cmd, opts)
  end

  defp sent!(w, from, fields \\ []) do
    {:ok, %{handoff_id: id}} = send_handoff(w, from, fields)
    id
  end

  defp inbox(w, actor, cmd \\ %{}) do
    {:ok, %{handoffs: handoffs}} = Inbox.run(w.d, actor, cmd, @claude)
    handoffs
  end

  defp ids(handoffs), do: Enum.map(handoffs, & &1.handoff_id)

  defp all(w), do: w.d.handoffs.list(w.d.scope)

  defp ack(w, actor, id),
    do: Acknowledge.run(w.d, actor, %{request_id: req(), handoff_id: id}, @claude)

  defp reply(w, actor, id),
    do: Reply.run(w.d, actor, %{request_id: req(), handoff_id: id, text: "Ok"}, @claude)

  describe "domain" do
    @now ~U[2027-01-10 10:00:00Z]
    @anchor %{type: :area, id: "projects"}

    defp handoff(fields \\ %{}) do
      base = %Handoff{
        id: "handoff_1",
        sender: "pedro",
        to: "ana",
        anchor: @anchor,
        area: "projects",
        expires_at: DateTime.add(@now, 3600)
      }

      message = %{by: "pedro", key: "muse", key_id: "k-muse", from_sender?: true, at: @now}
      struct!(Handoff.add_message(base, message), fields)
    end

    defp check(handoff, attrs \\ %{}),
      do:
        Handoff.supersedable(
          handoff,
          Map.merge(%{sender: "pedro", to: "ana", anchor: @anchor}, attrs),
          @now
        )

    test "HO10 HO13 only its own sender, same recipient and anchor, untouched and alive" do
      assert check(handoff()) == :ok
      assert check(handoff(), %{sender: "ana"}) == {:error, :not_found}
      assert check(handoff(%{expires_at: @now})) == {:error, :not_found}
      assert check(handoff(%{acks: [%{by: "ana", seen: 1}]})) == {:error, :acknowledged}
      assert check(handoff(%{status: :superseded})) == {:error, :already_superseded}
      assert check(handoff(), %{to: "marta"}) == {:error, :other_recipient}

      assert check(handoff(), %{anchor: %{type: :area, id: "regulations"}}) ==
               {:error, :other_anchor}

      answered = Handoff.add_message(handoff(), %{by: "ana", from_sender?: false, at: @now})
      assert check(answered) == {:error, :replied}

      more = Handoff.add_message(handoff(), %{by: "pedro", from_sender?: true, at: @now})
      assert check(more) == :ok
    end

    test "HO11 a superseded one names the new one and waits for nobody" do
      replaced = Handoff.supersede(handoff(), "handoff_2")
      assert %{status: :superseded, superseded_by: "handoff_2"} = replaced
      refute Handoff.pending?(replaced, %{id: "ana", roles: []}, %{id: "k", name: "k"})
    end
  end

  test "HO10 HO11 the recipient sees and counts only the last one, the sender both" do
    w = setup()
    old = sent!(w, "pedro")
    Tejente.Knowledge.Test.InMemory.Clock.advance_days(w.env, 1)
    new = sent!(w, "pedro", supersedes: old, text: "Look at this one instead.")

    assert [%{handoff_id: ^new, supersedes: ^old, pending: true, note: note}] = inbox(w, "ana")
    assert note =~ old
    assert {:ok, %{pending: 1}} = PendingHandoffs.run(w.d, "ana", %{}, @claude)

    assert [%{handoff_id: ^old, status: :superseded, superseded_by: ^new, pending: false}] =
             inbox(w, "ana", %{handoff_id: old})

    assert [%{handoff_id: ^new}, %{handoff_id: ^old, status: :superseded, note: replaced}] =
             inbox(w, "pedro")

    assert replaced =~ new
  end

  test "HO10 to a role, and between two agents of one person" do
    w = setup()
    opts = Map.put(@muse, :members, ["ana"])
    {:ok, %{handoff_id: old}} = send_handoff(w, "pedro", [to: "role:manager"], opts)

    assert {:ok, %{handoff_id: _}} =
             send_handoff(w, "pedro", [to: "role:manager", supersedes: old], opts)

    mine = sent!(w, "pedro", to: "pedro")

    assert {:ok, %{handoff_id: new}} =
             send_handoff(w, "pedro", [to: "pedro", supersedes: mine], @claude)

    assert {:ok, %{pending: 1}} =
             PendingHandoffs.run(w.d, "pedro", %{}, %{key: "third", key_id: "k3"})

    assert new in ids(inbox(w, "pedro"))
  end

  test "HO13 once acknowledged or replied it is a conversation: conflict, and nothing is sent" do
    w = setup()
    taken = sent!(w, "pedro")
    {:ok, _} = ack(w, "ana", taken)

    assert {:error, %{code: :conflict, message: message}} =
             send_handoff(w, "pedro", supersedes: taken)

    assert message =~ "acknowledged"

    answered = sent!(w, "pedro")
    {:ok, _} = reply(w, "ana", answered)

    assert {:error, %{code: :conflict, message: message}} =
             send_handoff(w, "pedro", supersedes: answered)

    assert message =~ "replied"
    assert Enum.sort(Enum.map(all(w), & &1.id)) == Enum.sort([taken, answered])
  end

  test "HO13 someone else's, the recipient's, a missing or an expired one is not_found" do
    w = setup()
    old = sent!(w, "pedro")
    before = all(w)

    assert {:error, %{code: :not_found}} = send_handoff(w, "marta", supersedes: old)
    assert {:error, %{code: :not_found}} = send_handoff(w, "ana", supersedes: old)
    assert {:error, %{code: :not_found}} = send_handoff(w, "pedro", supersedes: "handoff_nope")
    assert all(w) == before

    Tejente.Knowledge.Test.InMemory.Clock.advance_days(w.env, 30)
    assert {:error, %{code: :not_found}} = send_handoff(w, "pedro", supersedes: old)
    assert all(w) == before
  end

  test "HO13 another recipient, another anchor or already replaced is a conflict saying which" do
    w = setup()
    old = sent!(w, "pedro")

    assert {:error, %{code: :conflict, message: message}} =
             send_handoff(w, "pedro", to: "marta", supersedes: old)

    assert message =~ "recipient"

    assert {:error, %{code: :conflict, message: message}} =
             send_handoff(w, "pedro", area: "regulations", supersedes: old)

    assert message =~ "anchor"
    assert [%{status: :open}] = all(w)

    new = sent!(w, "pedro", supersedes: old)

    assert {:error, %{code: :conflict, message: message}} =
             send_handoff(w, "pedro", supersedes: old)

    assert message =~ new
    assert length(all(w)) == 2
  end

  test "HO12 reply and ack of a replaced one fail naming the new one" do
    w = setup()
    old = sent!(w, "pedro")
    new = sent!(w, "pedro", supersedes: old)

    for result <- [ack(w, "ana", old), reply(w, "ana", old), reply(w, "pedro", old)] do
      assert {:error, %{code: :conflict, message: message}} = result
      assert message =~ new
    end

    assert {:error, %{code: :not_found}} = ack(w, "marta", old)
  end

  test "HO14 without supersedes both go out and the answer says what is pending" do
    w = setup()
    assert {:ok, first} = send_handoff(w, "pedro", text: "First line.\nSecond line.")
    assert Enum.sort(Map.keys(first)) == [:expires_at, :handoff_id]

    assert {:ok, %{pending_on_same_anchor: [pending], hint: hint}} = send_handoff(w, "pedro")
    assert %{handoff_id: id, text: "First line.", created_at: %DateTime{}} = pending
    assert id == first.handoff_id
    assert hint =~ "supersedes"
    assert length(all(w)) == 2

    # another recipient, another anchor, another sender or one already taken is not "the same"
    for fields <- [[to: "marta"], [area: "regulations"]] do
      assert {:ok, result} = send_handoff(w, "pedro", fields)
      refute Map.has_key?(result, :pending_on_same_anchor)
    end

    assert {:ok, result} = send_handoff(w, "marta")
    refute Map.has_key?(result, :pending_on_same_anchor)
  end

  test "HO15 the replaced one is in its history and in Actividad" do
    w = setup()
    old = sent!(w, "pedro")
    new = sent!(w, "pedro", supersedes: old)

    assert "HandoffSuperseded" in event_types(w)

    for actor <- ["pedro", "ana"] do
      assert {:ok, %{entries: entries}} = History.run(w.d, actor, %{id: old}, %{handoffs: true})
      assert [%{type: "HandoffSent"}, %{type: "HandoffSuperseded", summary: summary}] = entries
      assert summary =~ new
    end

    assert {:error, %{code: :not_found}} =
             History.run(w.d, "marta", %{id: old}, %{handoffs: true})

    assert {:error, %{code: :not_found}} = History.run(w.d, "pedro", %{id: old})

    {:ok, %{items: items}} = ListActivity.run(w.d, "pedro", %{}, %{})

    assert [{:handoff_sent, :pending}, {:handoff_superseded, :no}] =
             items |> Enum.map(&{&1.verb, &1.result}) |> Enum.sort()
  end

  test "HO16 the replaced message still counts, and a repeated request does nothing twice" do
    w = setup()
    w = %{w | d: %{w.d | config: %{w.d.config | handoff_per_hour: 3}}}
    old = sent!(w, "pedro")
    cmd = %{request_id: req(), to: "ana", area: "projects", text: "New.", supersedes: old}

    assert {:ok, first} = Send.run(w.d, "pedro", cmd, @muse)
    assert {:ok, ^first} = Send.run(w.d, "pedro", cmd, @muse)
    assert length(all(w)) == 2
    assert Enum.count(event_types(w), &(&1 == "HandoffSuperseded")) == 1

    sent!(w, "pedro", to: "marta")
    assert {:error, %{code: :rate_limited}} = send_handoff(w, "pedro", to: "marta")
  end

  test "handoffs stored without the new fields are read the same" do
    old = Codec.encode(handoff())
    stored = update_in(old["f"], &Map.drop(&1, ["supersedes", "superseded_by"]))
    json = stored |> Jason.encode!() |> Jason.decode!()

    assert Codec.decode(json) == handoff()
  end
end
