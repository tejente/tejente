defmodule Tejente.Knowledge.PointerHealthDomainTest do
  @moduledoc "PT29–PT31 (SPRINT-026): the health of a pointer, pure."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Pointers.Domain.{AnswerInstruction, Pointer}

  @t0 ~U[2026-01-01 00:00:00Z]

  defp days(n), do: DateTime.add(@t0, n * 86_400)

  defp active do
    {:ok, p} =
      Pointer.propose(%{
        id: "pointer_1",
        area: "projects",
        name: "ERP",
        description: "Billing",
        destination: "entity_1",
        by: "pedro",
        at: @t0
      })

    {:ok, p} = Pointer.approve(p, "marta", @t0)
    p
  end

  test "PT29 marking broken needs a reason; ok afterwards clears it and records who and when" do
    assert {:error, %{code: :reason_required}} =
             Pointer.mark_broken(active(), "ana", days(1), " ")

    {:ok, broken} = Pointer.mark_broken(active(), "ana", days(1), "The server is gone")
    assert broken.health == :broken
    assert broken.broken_at == days(1)
    assert broken.broken_reason == "The server is gone"
    assert %{kind: :broken, since: since, notified_at: nil, gap_id: nil} = broken.episode
    assert since == days(1)

    {:ok, again} = Pointer.mark_broken(broken, "ana", days(2), "Still gone")
    assert again.episode.since == days(1)
    assert again.broken_at == days(2)

    {:ok, ok} = Pointer.verify(again, "ana", days(3))
    assert %{health: :ok, broken_reason: nil, broken_at: nil, episode: nil} = ok
    assert ok.last_verified_at == days(3)
    assert ok.verified_by == "ana"

    assert Enum.map(ok.history, & &1.kind) |> Enum.take(-3) == [
             :marked_broken,
             :marked_broken,
             :verified
           ]
  end

  test "PT29 only an active pointer is verified" do
    {:ok, retired} = Pointer.retire(active(), "marta", days(1), "gone", [])
    assert {:error, %{code: :invalid_transition}} = Pointer.verify(retired, "ana", days(2))

    assert {:error, %{code: :invalid_transition}} =
             Pointer.mark_broken(retired, "ana", days(2), "x")

    assert Pointer.health_at(retired, days(999), 365) == nil
  end

  test "PT30 stale after more than the freshness days since the approval or the last verification" do
    p = active()
    assert Pointer.health_at(p, days(365), 365) == :ok
    assert Pointer.health_at(p, days(366), 365) == :stale
    assert Pointer.health_at(p, days(11), 10) == :stale

    {:ok, verified} = Pointer.verify(p, "ana", days(300))
    assert Pointer.health_at(verified, days(600), 365) == :ok
    assert Pointer.health_at(verified, days(666), 365) == :stale

    {:ok, broken} = Pointer.mark_broken(p, "ana", days(1), "x")
    assert Pointer.health_at(broken, days(999), 365) == :broken
  end

  test "PT32 one episode per staleness; a gap follows into the broken episode" do
    stale = Pointer.mark_stale(active(), "system:scheduler", days(366))
    assert stale.health == :stale
    assert Pointer.mark_stale(stale, "system:scheduler", days(367)) == stale

    with_gap = stale |> Pointer.notified(days(366)) |> Pointer.gap_opened("gap_1")
    {:ok, broken} = Pointer.mark_broken(with_gap, "ana", days(370), "x")
    assert %{kind: :broken, notified_at: nil, gap_id: "gap_1"} = broken.episode

    assert %{health: :ok, episode: nil} = Pointer.freshen(stale)
  end

  test "PT31 the broken instruction forbids using it and names the owner; the stale one asks to verify" do
    text = AnswerInstruction.broken("pointer_1", "role:partner")
    assert text =~ "Do not use this pointer"
    assert text =~ "never invent"
    assert text =~ "role:partner"

    assert AnswerInstruction.stale("Read it.", "pointer_1", 365) =~ "action verify, id pointer_1"
  end
end
