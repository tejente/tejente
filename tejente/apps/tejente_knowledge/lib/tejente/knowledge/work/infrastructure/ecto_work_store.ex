defmodule Tejente.Knowledge.Work.Infrastructure.EctoWorkStore do
  @moduledoc """
  Work: the object in `data`, the area and the state beside it to filter. What links it to a case and its
  timing (`Work.detached_fields/0`) is only in columns (ADR-081, ADR-082). The claims it links to are also in
  `work_claims`, kept by triggers; a work not linked yet (`claims_linked` NULL) is read from `data` (PF19,
  ADR-146).
  """
  @behaviour Tejente.Knowledge.Work.Domain.WorkStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}
  alias Tejente.Knowledge.Work.Domain.Work

  @select "SELECT data, case_id, phase, visit, role, expected_time, expected_at, late_at, system FROM knowledge.work_items"

  @impl true
  def get(reader, id) do
    case load(
           @select <> " WHERE network_id = $1 AND id = $2" <> Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [work] -> work
      [] -> nil
    end
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    load(
      @select <> " WHERE network_id = $1 AND id = ANY($2)" <> Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def list(reader, f) do
    load(
      @select <>
        """
         WHERE network_id = $1
          AND ($2::text[] IS NULL OR area = ANY($2))
          AND ($3::text[] IS NULL OR state = ANY($3))
          AND ($4::text[] IS NULL OR id = ANY(ARRAY(
                SELECT work_id FROM knowledge.work_claims WHERE network_id = $1 AND claim_id = ANY($4)
                UNION ALL
                SELECT id FROM knowledge.work_items
                 WHERE network_id = $1 AND claims_linked IS NULL
                   AND ($2::text[] IS NULL OR area = ANY($2))
                   AND ($3::text[] IS NULL OR state = ANY($3))
                   AND data @> ANY($5::jsonb[]))))
        ORDER BY seq
        """ <> Sql.for_update(reader),
      [
        Sql.network(reader),
        f[:areas],
        f[:states] && Enum.map(f[:states], &Atom.to_string/1),
        f[:claims],
        f[:claims] && Enum.map(f[:claims], &linked_to/1)
      ]
    )
  end

  @impl true
  def count_by_area(_reader, [], _states), do: %{}

  def count_by_area(reader, areas, states) do
    rows =
      Sql.rows(
        """
        SELECT area, count(*) FROM knowledge.work_items
         WHERE network_id = $1 AND area = ANY($2) AND state = ANY($3)
         GROUP BY area
        """,
        [Sql.network(reader), areas, Enum.map(states, &Atom.to_string/1)]
      )

    Map.new(rows, fn [area, count] -> {area, count} end)
  end

  @impl true
  def save(tx, work) do
    Sql.run(
      """
      INSERT INTO knowledge.work_items
        (network_id, id, area, state, data, case_id, phase, visit, role, expected_time, expected_at, late_at,
         system)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
      ON CONFLICT (network_id, id)
      DO UPDATE SET area = $3, state = $4, data = $5, case_id = $6, phase = $7, visit = $8, role = $9,
        expected_time = $10, expected_at = $11, late_at = $12, system = $13
      """,
      [
        Sql.network(tx),
        work.id,
        work.area,
        Atom.to_string(work.state),
        Codec.encode_without(work, Work.detached_fields()),
        work.case_id,
        work.phase,
        work.visit,
        work.role,
        work.expected_time,
        work.expected_at,
        work.late_at,
        work.system
      ]
    )

    :ok
  end

  # What `data` contains when the work links to the claim: for the works not linked yet.
  defp linked_to(claim), do: %{"f" => %{"links" => Codec.encode([%{type: :claim, id: claim}])}}

  defp load(sql, params) do
    for [data | beside] <- Sql.rows(sql, params) do
      struct!(Codec.decode(data), Enum.zip(Work.detached_fields(), beside))
    end
  end
end
