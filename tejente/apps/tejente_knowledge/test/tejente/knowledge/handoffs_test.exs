defmodule Tejente.Knowledge.HandoffsTest do
  # HO1..HO7, HO9 (ADR-046): work passed to somebody, anchored to something of the network.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, ExpireHandoffs, Inbox, Reply, Send}

  @muse %{key: "muse", key_id: "k-muse"}
  @claude %{key: "claude-code", key_id: "k-claude"}
  @other %{key: "other", key_id: "k-other"}

  defp send_handoff(w, from, fields, opts \\ @muse) do
    cmd =
      Map.merge(
        %{request_id: req(), to: "ana", area: "projects", text: "Please look."},
        Map.new(fields)
      )

    Send.run(w.d, from, cmd, opts)
  end

  defp inbox(w, actor, opts, cmd \\ %{}) do
    {:ok, %{handoffs: handoffs}} = Inbox.run(w.d, actor, cmd, opts)
    handoffs
  end

  test "HO1 it needs exactly one anchor that every recipient can see" do
    w = setup()

    assert {:error, %{code: :anchor_required}} =
             Send.run(w.d, "pedro", %{request_id: req(), to: "ana", text: "hi"}, @muse)

    assert {:error, %{code: :anchor_required}} =
             send_handoff(w, "pedro", claim_id: "claim_x")

    assert {:error, %{code: :anchor_not_found}} =
             send_handoff(w, "pedro", area: nil, claim_id: "claim_missing")

    assert {:error, %{code: :unknown_recipient}} = send_handoff(w, "pedro", to: "nobody")
    assert {:ok, %{handoff_id: _}} = send_handoff(w, "pedro", [])
  end

  test "HO2 HO4 HO9 only the two sides see it" do
    w = setup()
    {:ok, %{handoff_id: id}} = send_handoff(w, "pedro", [])

    assert [%{handoff_id: ^id, pending: true} = got] = inbox(w, "ana", @claude)
    assert got.instruction =~ "request"
    assert [%{pending: false}] = inbox(w, "pedro", @muse)
    assert inbox(w, "marta", @claude) == []
    assert inbox(w, "marta", @claude, %{handoff_id: id}) == []
  end

  test "HO3 HO5 one agent to another of the same person, taken and answered" do
    w = setup()

    {:ok, %{handoff_id: id}} =
      send_handoff(w, "pedro", to: "pedro", agent: %{id: "k-claude", name: "claude-code"})

    there = %{@claude | key_id: "k-claude"} |> Map.put(:available, ["k-claude"])
    elsewhere = Map.put(@other, :available, ["k-claude"])

    assert [%{pending: false}] = inbox(w, "pedro", Map.put(@muse, :available, ["k-claude"]))
    assert [%{pending: true, agent: "claude-code"}] = inbox(w, "pedro", there)
    # another agent sees it and may take it, without it counting as its own
    assert [%{pending: false}] = inbox(w, "pedro", elsewhere)
    # nobody offers that agent any more: it is for any of them
    assert [%{pending: true}] = inbox(w, "pedro", Map.put(@other, :available, []))

    assert {:ok, %{status: :acknowledged}} =
             Acknowledge.run(w.d, "pedro", %{request_id: req(), handoff_id: id}, there)

    assert [%{pending: false, acks: [%{agent: "claude-code"}]}] = inbox(w, "pedro", there)

    {:ok, _} = Reply.run(w.d, "pedro", %{request_id: req(), handoff_id: id, text: "Done"}, there)
    assert [%{pending: true, messages: [_, _]}] = inbox(w, "pedro", @muse)
  end

  test "HO6 it expires and is gone" do
    w = setup()
    {:ok, %{handoff_id: id}} = send_handoff(w, "pedro", expires_in_days: 2)
    Tejente.Knowledge.Test.InMemory.Clock.advance_days(w.env, 3)

    assert inbox(w, "ana", @claude) == []
    assert {:ok, %{expired: [^id]}} = ExpireHandoffs.run(w.d)
    assert "HandoffExpired" in event_types(w)
  end

  test "HO7 at most 30 an hour, and the error says so" do
    w = setup()
    for _ <- 1..30, do: {:ok, _} = send_handoff(w, "pedro", [])

    assert {:error, %{code: :rate_limited, message: message}} = send_handoff(w, "pedro", [])
    assert message =~ "At most 30 "
  end

  test "HO7 the limit is the configured one (TEJENTE_HANDOFF_LIMIT_PER_HOUR), per actor" do
    w = Tejente.Knowledge.Test.Fixture.setup(config: %{handoff_per_hour: 5})
    for _ <- 1..5, do: {:ok, _} = send_handoff(w, "pedro", [])

    assert {:error, %{code: :rate_limited, message: message}} = send_handoff(w, "pedro", [])
    assert message =~ "At most 5 "
    assert {:ok, _} = send_handoff(w, "marta", [])
  end
end
