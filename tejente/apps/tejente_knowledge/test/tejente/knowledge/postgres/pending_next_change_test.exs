defmodule Tejente.Knowledge.Postgres.PendingNextChangeTest do
  # PF24, PF26 (SPRINT-159, ADR-148): the index the claims by end enter, and the instants of a tray written by
  # the release before.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [claim: 2, req: 0]

  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Rebuild, Sources}
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, Sql}
  alias Tejente.Knowledge.Test.{Postgres, QueryCount}

  @moduletag :postgres

  @area "projects"
  @key %{
    key: "claude",
    key_id: "k-claude",
    permissions: Enum.map(Sources.all(), & &1.permission())
  }

  # what `put/4` sent in the release before this one
  @release_before """
  INSERT INTO knowledge.pending_trays
    (network_id, key_id, actor_id, ready, data, due_at, verified_at)
  VALUES ($1, $2, $3, $4, $5, $6, $7)
  ON CONFLICT (network_id, key_id)
  DO UPDATE SET actor_id = $3, ready = $4, data = $5, due_at = $6, verified_at = $7
  """

  setup_all do: Postgres.real_connections()

  setup do
    %{w: Postgres.world()}
  end

  defp from_now(w, days), do: DateTime.add(w.d.clock.now(w.d.scope), days * 86_400)

  defp apply!(w), do: {:ok, %{failed: []}} = ApplyChanges.run(w.d)

  defp save_claim(w, id, days, fields \\ []) do
    fields = [area: @area, state: :active, valid_until: from_now(w, days)] ++ fields
    :ok = w.d.uow.in_area(w.d.scope, @area, &w.d.claims.save(&1, claim(id, fields)))
  end

  defp tray(w), do: w.d.trays.get(w.d.scope, "k-claude")

  defp column do
    %{rows: [[value]]} =
      Repo.query!("SELECT next_by_source FROM knowledge.pending_trays WHERE key_id = 'k-claude'")

    value
  end

  defp dates(t) do
    micro = &(&1 && DateTime.to_unix(&1, :microsecond))
    {micro.(t.due_at), Map.new(t.next_by_source || %{}, fn {k, v} -> {k, micro.(v)} end)}
  end

  test "PF26 the release before writes the tray: its instants are forgotten and computed again",
       %{w: w} do
    save_claim(w, "claim_1", 100)
    {:ok, _} = Pending.run(w.d, "marta", %{}, @key)
    apply!(w)

    cmd = %{request_id: req(), to: "marta", area: @area, text: "Look."}
    {:ok, _} = Send.run(w.d, "pedro", cmd, %{key: "muse", key_id: "k-muse"})
    apply!(w)
    assert %{} = column()
    before = tray(w)

    # it computes its tray again: same `verified_at`, and it says nothing of the column
    %{rows: [[network, data]]} =
      Repo.query!(
        "SELECT network_id, data FROM knowledge.pending_trays WHERE key_id = 'k-claude'"
      )

    w.d.uow.in_area(w.d.scope, @area, fn _tx ->
      Sql.run(@release_before, [
        network,
        "k-claude",
        "marta",
        true,
        data,
        before.due_at,
        before.verified_at
      ])
    end)

    assert column() == nil
    assert tray(w).next_by_source == nil

    # what it never wrote: a claim that warns before the handoff ends
    save_claim(w, "claim_2", 16)
    :ok = w.d.uow.in_area(w.d.scope, @area, &w.d.trays.note(&1, "ClaimPublished"))
    apply!(w)

    kept = dates(tray(w))
    assert kept |> elem(1) |> map_size() == 5
    assert {elem(kept, 0), elem(kept, 1).expiring} == {elem(kept, 1).expiring, elem(kept, 0)}

    assert :built = Rebuild.key(w.d, "k-claude")
    assert dates(tray(w)) == kept
  end

  test "PF24 the claims by end are read through claims_expiry as the tenant role", %{w: w} do
    now = w.d.clock.now(w.d.scope)

    Repo.query!(
      """
      INSERT INTO knowledge.claims (network_id, id, area, state, valid_until, source_location, data)
      SELECT $1, 'c' || n, 'projects', 'active', $2::timestamptz + n * interval '1 hour', 'x', '{}'
      FROM generate_series(1, 20000) n
      """,
      [w.d.scope.network_id, now]
    )

    Repo.query!("ANALYZE knowledge.claims")

    {_, statements} =
      QueryCount.count(fn ->
        # the rows carry no claim: only the query is wanted
        try do
          w.d.claims.list_by_expiry(w.d.scope, ["projects"], [:active, :suspect], now, 5)
        rescue
          _ -> :rows_without_a_claim
        end
      end)

    %{sql: sql, params: params} = Enum.find(statements, &(&1.sql =~ "ORDER BY valid_until"))

    {:ok, plan} =
      Repo.transaction(fn ->
        Sql.unit_of_work(w.d.scope.network_id, :any, fn ->
          %{rows: rows} = Repo.query!("EXPLAIN " <> sql, params)
          Enum.map_join(rows, "\n", &hd/1)
        end)
      end)

    assert plan =~ "claims_expiry", plan
    # the end is a condition of the index, not a filter after reading
    assert plan =~ ~r/Index Cond:.*valid_until/, plan
  end
end
