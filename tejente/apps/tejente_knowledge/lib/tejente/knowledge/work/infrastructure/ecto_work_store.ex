defmodule Tejente.Knowledge.Work.Infrastructure.EctoWorkStore do
  @moduledoc """
  Work: the object in `data`, the area and the state beside it to filter. What links it to a case (`case_id`,
  `phase`, `visit`, `role`) is only in columns (ADR-081).
  """
  @behaviour Tejente.Knowledge.Work.Domain.WorkStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}
  alias Tejente.Knowledge.Work.Domain.Work

  @select "SELECT data, case_id, phase, visit, role FROM knowledge.work_items"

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
        ORDER BY seq
        """ <> Sql.for_update(reader),
      [Sql.network(reader), f[:areas], f[:states] && Enum.map(f[:states], &Atom.to_string/1)]
    )
  end

  @impl true
  def save(tx, work) do
    Sql.run(
      """
      INSERT INTO knowledge.work_items (network_id, id, area, state, data, case_id, phase, visit, role)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
      ON CONFLICT (network_id, id)
      DO UPDATE SET area = $3, state = $4, data = $5, case_id = $6, phase = $7, visit = $8, role = $9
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
        work.role
      ]
    )

    :ok
  end

  defp load(sql, params) do
    for [data, case_id, phase, visit, role] <- Sql.rows(sql, params) do
      %{Codec.decode(data) | case_id: case_id, phase: phase, visit: visit, role: role}
    end
  end
end
