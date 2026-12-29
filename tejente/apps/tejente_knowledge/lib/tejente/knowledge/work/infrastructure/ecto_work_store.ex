defmodule Tejente.Knowledge.Work.Infrastructure.EctoWorkStore do
  @moduledoc """
  Work: the object in `data`, the area and the state beside it to filter. What links it to a case and its
  timing (`Work.detached_fields/0`) is only in columns (ADR-081, ADR-082). The claims it links to are also in
  `work_claims`, kept by triggers; a work not linked yet (`claims_linked` NULL) is read from `data` (PF19,
  ADR-146).
  """
  @behaviour Tejente.Knowledge.Work.Domain.WorkStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}
  alias Tejente.Knowledge.Work.Domain.{Work, WorkRow}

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

  # `phase` and `system` are columns; the rest of the row comes from one expansion of `data`.
  @impl true
  def list_rows(_reader, %{areas: []}), do: []
  def list_rows(_reader, %{ids: []}), do: []

  def list_rows(reader, f) do
    words? = f[:words?] == true

    rows =
      Sql.rows(
        """
        SELECT w.id, w.area, w.state, x.priority->>'$a', x.due_at, x.author, x.created_at, x.assignees,
               x.links, w.phase, w.system,
               CASE WHEN $5 THEN x.title END, CASE WHEN $5 THEN x.description END
        FROM knowledge.work_items w
        CROSS JOIN LATERAL jsonb_to_record(w.data->'f') AS x(
          priority jsonb, due_at jsonb, author text, created_at jsonb, assignees jsonb, links jsonb,
          title text, description text)
        WHERE w.network_id = $1
          AND ($2::text[] IS NULL OR w.area = ANY($2))
          AND ($3::text[] IS NULL OR w.state = ANY($3))
          AND ($4::text[] IS NULL OR w.id = ANY($4))
        """,
        [
          Sql.network(reader),
          f[:areas],
          f[:states] && Enum.map(f[:states], &Atom.to_string/1),
          f[:ids],
          words?
        ]
      )

    Enum.map(rows, &row(&1, words?))
  end

  defp row([id, area, state, priority, due, author, created, assignees, links | rest], words?) do
    [phase, system, title, description] = rest
    words = if words?, do: %{title: title, description: description}, else: %{}

    struct!(
      WorkRow,
      Map.merge(words, %{
        id: id,
        area: area,
        state: String.to_existing_atom(state),
        priority: if(priority, do: String.to_existing_atom(priority), else: :normal),
        due_at: Codec.decode(due),
        author: author,
        created_at: Codec.decode(created),
        assignees: Codec.decode(assignees) || [],
        links: Codec.decode(links) || [],
        phase: phase,
        system: system
      })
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
