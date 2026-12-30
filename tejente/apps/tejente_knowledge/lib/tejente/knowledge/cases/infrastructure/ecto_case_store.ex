defmodule Tejente.Knowledge.Cases.Infrastructure.EctoCaseStore do
  @moduledoc "Cases: the object in `data`, the area, workflow and state beside it to filter."
  @behaviour Tejente.Knowledge.Cases.Domain.CaseStore

  alias Tejente.Knowledge.Cases.Domain.CaseRow
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.cases WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [found] -> found
      [] -> nil
    end
  end

  @impl true
  def list(reader, filter) do
    period = filter[:period] || %{since: nil, until: nil}

    Sql.objects(
      """
      SELECT data FROM knowledge.cases
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text[] IS NULL OR state = ANY($3))
        AND ($4::text IS NULL OR workflow_id = $4)
        AND ($5::bigint IS NULL OR (data->'f'->>'version')::bigint = $5)
        AND ($6::timestamptz IS NULL OR state = 'open'
          OR (COALESCE((data->'f'->'ended_at'->>'$dt')::timestamptz >= $6, true)
            AND COALESCE((data->'f'->'created_at'->>'$dt')::timestamptz <= $7::timestamptz, true)))
      ORDER BY seq
      LIMIT $8::bigint
      """ <> Sql.for_update(reader),
      [
        Sql.network(reader),
        filter[:areas],
        filter[:states] && Enum.map(filter[:states], &Atom.to_string/1),
        filter[:workflow_id],
        filter[:version],
        period.since,
        period.until,
        filter[:limit]
      ]
    )
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    Sql.objects(
      "SELECT data FROM knowledge.cases WHERE network_id = $1 AND id = ANY($2)" <>
        Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def list_rows(_reader, %{areas: []}), do: []

  def list_rows(reader, filter) do
    rows =
      Sql.rows(
        """
        SELECT id, area, state, workflow_id, data->'f'->>'name', data->'f'->'created_at'
        FROM knowledge.cases
        WHERE network_id = $1
          AND ($2::text[] IS NULL OR area = ANY($2))
          AND ($3::text[] IS NULL OR state = ANY($3))
        """,
        [
          Sql.network(reader),
          filter[:areas],
          filter[:states] && Enum.map(filter[:states], &Atom.to_string/1)
        ]
      )

    for [id, area, state, workflow, name, created] <- rows do
      %CaseRow{
        id: id,
        area: area,
        state: String.to_existing_atom(state),
        workflow_id: workflow,
        name: name,
        created_at: Codec.decode(created)
      }
    end
  end

  @impl true
  def save(tx, c) do
    Sql.run(
      """
      INSERT INTO knowledge.cases (network_id, id, area, workflow_id, state, data)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, id) DO UPDATE SET state = $5, data = $6
      """,
      [
        Sql.network(tx),
        c.id,
        c.area,
        c.workflow_id,
        Atom.to_string(c.state),
        Codec.encode(c)
      ]
    )

    :ok
  end
end
