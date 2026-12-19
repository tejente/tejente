defmodule Tejente.Knowledge.Postgres.RowLocksTest do
  # PostgreSQL only: a read with `tx` holds the row against writers of OTHER areas (ADR-017).
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [claim: 2, gap: 2, dispute: 2]

  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    %{a: Postgres.world(areas: [], actors: []).d}
  end

  # Two writers of different areas increment the same counter; the second starts while the first
  # holds its read, and has to wait for it.
  defp both_increment(d, increment) do
    d.uow.in_area(d.scope, "a", fn tx ->
      increment.(tx, fn -> Process.put(:second, start_second(d, increment)) end)
    end)

    Task.await(Process.get(:second))
  end

  defp start_second(d, increment) do
    task = Task.async(fn -> d.uow.in_area(d.scope, "b", &increment.(&1, fn -> :ok end)) end)
    Process.sleep(100)
    task
  end

  test "CC1 claims: no update is lost", %{a: d} do
    d.uow.in_area(d.scope, "a", &d.claims.save(&1, claim("claim_1", area: "a")))

    both_increment(d, fn tx, pause ->
      current = d.claims.get(tx, "claim_1")
      pause.()
      :ok = d.claims.save(tx, %{current | version: current.version + 1})
    end)

    assert d.claims.get(d.scope, "claim_1").version == 3
  end

  test "CC1 gaps: no update is lost", %{a: d} do
    d.uow.in_area(d.scope, "a", &d.gaps.save(&1, gap("gap_1", state: :open)))

    both_increment(d, fn tx, pause ->
      [current] = d.gaps.list(tx, %{states: [:open]})
      pause.()
      :ok = d.gaps.save(tx, %{current | count: current.count + 1})
    end)

    assert d.gaps.get(d.scope, "gap_1").count == 3
  end

  test "CC1 disputes: no update is lost", %{a: d} do
    d.uow.in_area(d.scope, "a", &d.disputes.save(&1, dispute("dispute_1", claim: "claim_1")))

    both_increment(d, fn tx, pause ->
      [current] = d.disputes.find_open_involving(tx, "claim_1")
      pause.()
      :ok = d.disputes.save(tx, %{current | escalation_level: current.escalation_level + 1})
    end)

    assert d.disputes.get(d.scope, "dispute_1").escalation_level == 2
  end
end
