defmodule Tejente.Knowledge.Postgres.QueryColumnsTest do
  # PF19-PF21 (SPRINT-157, ADR-146): the columns and the side table the handoff and work lists read, kept by
  # triggers, and the rows written before them.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Contracts.Helpers

  alias Tejente.Knowledge.Infrastructure.QueryColumnsFill
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo}
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Work.Domain.Work

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    w = Postgres.world()
    %{a: %{d: w.d}}
  end

  defp link_to(id), do: %{type: :claim, id: id}
  defp message(by), do: %{id: "m", by: by, at: day(1), text: "Text."}

  defp seed(a) do
    write(a, fn tx ->
      save = &(:ok = a.d.handoffs.save(tx, handoff(&1, &2)))
      save.("h1", sender: "marta", to: "ana", messages: [message("marta"), message("ana")])
      save.("h2", sender: "luis", to: "role:partner", messages: [message("luis")])
      save.("h3", sender: "ana", to: "luis", expires_at: day(5))
      save.("h4", sender: "eva", to: "eva", expires_at: day(3))

      :ok = a.d.work.save(tx, work("w1", links: [link_to("claim_1"), link_to("claim_2")]))
      :ok = a.d.work.save(tx, work("w2", links: [%{type: :document, id: "claim_1"}]))
      :ok = a.d.work.save(tx, work("w3", links: [%{type: :gap, id: "g"}, link_to("claim_2")]))
      :ok = a.d.work.save(tx, work("w4", links: [link_to("claim_1")], state: :done))
      :ok = a.d.work.save(tx, work("w5"))
    end)
  end

  # what every list answers, whatever is filled
  defp assert_lists(a) do
    handoffs = &(a.d.handoffs.list(a.d.scope, &1) |> ids())
    assert handoffs.(%{}) == ~w(h1 h2 h3 h4)
    assert handoffs.(%{sides: ["ana"]}) == ~w(h1 h3)
    assert handoffs.(%{sides: ["marta", "role:partner"]}) == ~w(h1 h2)
    assert handoffs.(%{sides: []}) == []
    assert handoffs.(%{writer: "ana"}) == ~w(h1)
    assert handoffs.(%{ended_by: day(4)}) == ~w(h4)
    assert handoffs.(%{ended_by: day(5)}) == ~w(h3 h4)
    assert handoffs.(%{ended_by: day(5), sides: ["marta"]}) == []
    assert handoffs.(%{ended_by: day(5), sides: ["eva"]}) == ~w(h4)

    works = &(a.d.work.list(a.d.scope, &1) |> ids())
    assert works.(%{claims: ["claim_1"]}) == ~w(w1 w4)
    assert works.(%{claims: ["claim_2", "claim_1"], states: [:open]}) == ~w(w1 w3)
    assert works.(%{claims: ["claim_1"], areas: ["building"]}) == []
    assert works.(%{claims: ["claim_"]}) == []
    assert works.(%{claims: []}) == []
    assert works.(%{claims: nil}) == ~w(w1 w2 w3 w4 w5)
  end

  # as the rows written before the triggers are: an update that does not name `data` fires none
  defp unfill(handoffs, works) do
    Repo.query!(
      "UPDATE knowledge.handoffs SET sender = NULL, recipient = NULL, expires_at = NULL WHERE id = ANY($1)",
      [handoffs]
    )

    Repo.query!("UPDATE knowledge.work_items SET claims_linked = NULL WHERE id = ANY($1)", [works])

    Repo.query!("DELETE FROM knowledge.work_claims WHERE work_id = ANY($1)", [works])
  end

  defp unfilled do
    %{rows: [[handoffs, works]]} =
      Repo.query!("""
      SELECT (SELECT count(*) FROM knowledge.handoffs WHERE expires_at IS NULL),
             (SELECT count(*) FROM knowledge.work_items WHERE claims_linked IS NULL)
      """)

    {handoffs, works}
  end

  defp links do
    %{rows: rows} =
      Repo.query!("SELECT work_id, claim_id FROM knowledge.work_claims ORDER BY 1, 2")

    Enum.map(rows, &List.to_tuple/1)
  end

  test "PF19 the lists answer the same with old rows not filled, half filled and filled", %{a: a} do
    seed(a)
    assert unfilled() == {0, 0}
    assert_lists(a)

    unfill(~w(h1 h2 h3 h4), ~w(w1 w2 w3 w4 w5))
    assert unfilled() == {4, 5}
    assert links() == []
    assert_lists(a)

    unfill_none = fn ids, works ->
      Repo.query!("UPDATE knowledge.handoffs SET data = data WHERE id = ANY($1)", [ids])
      Repo.query!("UPDATE knowledge.work_items SET data = data WHERE id = ANY($1)", [works])
    end

    unfill_none.(~w(h2 h3), ~w(w3 w4))
    assert unfilled() == {2, 3}
    assert_lists(a)

    unfill_none.(~w(h1 h4), ~w(w1 w2 w5))
    assert unfilled() == {0, 0}
    assert_lists(a)
  end

  test "PF20 a row written by a release that knows no column is filled as it is written", %{a: a} do
    seed(a)

    # what the release before sends: the object and the columns it had
    Repo.query!(
      "INSERT INTO knowledge.handoffs (network_id, id, data) SELECT network_id, 'h9', " <>
        "jsonb_set(data, '{f,id}', '\"h9\"') FROM knowledge.handoffs WHERE id = 'h3'"
    )

    old = work("w9", links: [link_to("claim_9")])

    Repo.query!(
      "INSERT INTO knowledge.work_items (network_id, id, area, state, data) VALUES ($1, $2, $3, $4, $5)",
      [
        a.d.scope.network_id,
        "w9",
        old.area,
        "open",
        Codec.encode_without(old, Work.detached_fields())
      ]
    )

    assert unfilled() == {0, 0}

    assert a.d.handoffs.list(a.d.scope, %{ended_by: day(5), sides: ["ana"]}) |> ids() ==
             ~w(h3 h9)

    assert a.d.work.list(a.d.scope, %{claims: ["claim_9"]}) |> ids() == ~w(w9)
  end

  test "PF20 the links follow the work when it is saved again and when it goes", %{a: a} do
    seed(a)

    write(a, fn tx ->
      :ok = a.d.work.save(tx, work("w1", links: [link_to("claim_3")], title: "changed"))
    end)

    assert a.d.work.list(a.d.scope, %{claims: ["claim_1"]}) |> ids() == ~w(w4)
    assert a.d.work.list(a.d.scope, %{claims: ["claim_3"]}) |> ids() == ~w(w1)

    # unchanged links, another title: the same rows
    write(a, &(:ok = a.d.work.save(&1, work("w3", links: [link_to("claim_2")], title: "again"))))
    assert {"w3", "claim_2"} in links()

    Repo.query!("DELETE FROM knowledge.work_items WHERE id = 'w1'")
    refute Enum.any?(links(), &(elem(&1, 0) == "w1"))
  end

  test "PF21 the fill works in batches, can be run again and leaves nothing unfilled", %{a: a} do
    seed(a)
    unfill(~w(h1 h2 h3 h4), ~w(w1 w2 w3 w4 w5))
    network = a.d.scope.network_id

    assert QueryColumnsFill.run([network, "nobody"], batch: 2) ==
             %{handoffs: 4, work_items: 5, left: 0}

    assert unfilled() == {0, 0}
    assert {"w1", "claim_2"} in links()
    assert_lists(a)

    assert QueryColumnsFill.run([network], batch: 2) == %{handoffs: 0, work_items: 0, left: 0}
  end

  test "PF21 the fill ends when a row cannot be filled, and counts it", %{a: a} do
    network = a.d.scope.network_id

    Repo.query!(
      "INSERT INTO knowledge.handoffs (network_id, id, data) VALUES ($1, 'h1', '{}')",
      [network]
    )

    assert QueryColumnsFill.run([network], batch: 1) ==
             %{handoffs: 1, work_items: 0, left: 1}
  end
end
