defmodule Tejente.Knowledge.Work.Infrastructure.EctoDependencyStore do
  @moduledoc "The dependencies between works in `knowledge.work_dependencies`, all in columns (SPRINT-144)."
  @behaviour Tejente.Knowledge.Work.Domain.DependencyStore

  alias Tejente.Knowledge.Shared.Infrastructure.Sql
  alias Tejente.Knowledge.Work.Domain.Dependency

  @columns "id, work_id, depends_on, added_by, added_at, removed_by, removed_at, freed_by, stuck_told_at, owes_free, added_reason, removed_reason, told_to"
  @select "SELECT #{@columns} FROM knowledge.work_dependencies"

  @impl true
  def save(tx, %Dependency{} = dep) do
    Sql.run(
      """
      INSERT INTO knowledge.work_dependencies (network_id, #{@columns})
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
      ON CONFLICT (network_id, id)
      DO UPDATE SET removed_by = $7, removed_at = $8, freed_by = $9, stuck_told_at = $10, owes_free = $11,
        removed_reason = $13, told_to = $14
      """,
      [
        Sql.network(tx),
        dep.id,
        dep.work_id,
        dep.depends_on,
        dep.added_by,
        dep.added_at,
        dep.removed_by,
        dep.removed_at,
        dep.freed_by,
        dep.stuck_told_at,
        dep.owes_free,
        dep.added_reason,
        dep.removed_reason,
        dep.told_to
      ]
    )

    :ok
  end

  @impl true
  def of_works(_reader, []), do: []

  def of_works(reader, work_ids),
    do:
      load(@select <> " WHERE network_id = $1 AND work_id = ANY($2) ORDER BY seq", [
        Sql.network(reader),
        work_ids
      ])

  @impl true
  def dependents(reader, work_id),
    do:
      load(
        @select <>
          " WHERE network_id = $1 AND depends_on = $2 AND removed_at IS NULL ORDER BY seq",
        [Sql.network(reader), work_id]
      )

  @impl true
  def waiters(_reader, [], _limit), do: []

  def waiters(reader, targets, limit) do
    """
    SELECT DISTINCT d.work_id FROM knowledge.work_dependencies d
      JOIN knowledge.work_items w ON w.network_id = d.network_id AND w.id = d.work_id
     WHERE d.network_id = $1 AND d.depends_on = ANY($2) AND (d.removed_at IS NULL OR d.owes_free)
       AND w.state NOT IN ('done', 'rejected', 'obsolete')
     ORDER BY d.work_id LIMIT $3
    """
    |> Sql.rows([Sql.network(reader), targets, limit])
    |> Enum.map(&hd/1)
  end

  @impl true
  def reachable(_reader, []), do: []

  def reachable(reader, ids) do
    # `UNION` keeps each edge once, so a circle already stored ends the walk
    """
    WITH RECURSIVE reached(work_id, depends_on) AS (
      SELECT work_id, depends_on FROM knowledge.work_dependencies
       WHERE network_id = $1 AND removed_at IS NULL AND work_id = ANY($2)
      UNION
      SELECT d.work_id, d.depends_on FROM knowledge.work_dependencies d
        JOIN reached r ON d.work_id = r.depends_on
       WHERE d.network_id = $1 AND d.removed_at IS NULL
    )
    SELECT work_id, depends_on FROM reached
    """
    |> Sql.rows([Sql.network(reader), ids])
    |> Enum.map(&List.to_tuple/1)
  end

  @impl true
  def due(reader, limit) do
    # both halves read only what `work_dependencies_to_tell_index` holds: what still owes and nobody was told
    # is stuck, so what is resolved or already told is not gone through at each tick
    """
    SELECT d.work_id FROM knowledge.work_dependencies d
      JOIN knowledge.work_items w ON w.network_id = d.network_id AND w.id = d.work_id
     WHERE d.network_id = $1 AND d.owes_free
       AND (d.stuck_told_at IS NULL OR d.removed_at IS NOT NULL)
       AND NOT EXISTS (
         SELECT 1 FROM knowledge.work_dependencies o
           JOIN knowledge.work_items t ON t.network_id = o.network_id AND t.id = o.depends_on
          WHERE o.network_id = $1 AND o.work_id = d.work_id AND o.removed_at IS NULL
            AND t.state <> 'done')
    UNION
    SELECT d.work_id FROM knowledge.work_dependencies d
      JOIN knowledge.work_items t ON t.network_id = d.network_id AND t.id = d.depends_on
      JOIN knowledge.work_items w ON w.network_id = d.network_id AND w.id = d.work_id
     WHERE d.network_id = $1 AND d.owes_free AND d.removed_at IS NULL AND d.stuck_told_at IS NULL
       AND t.state IN ('rejected', 'obsolete') AND w.state = 'open'
    ORDER BY 1 LIMIT $2
    """
    |> Sql.rows([Sql.network(reader), limit])
    |> Enum.map(&hd/1)
  end

  defp load(sql, params) do
    for [id, work, on, by, at, removed_by, removed_at, freed_by, told_at, owes, why, why_not, to] <-
          Sql.rows(sql, params) do
      %Dependency{
        id: id,
        work_id: work,
        depends_on: on,
        added_by: by,
        added_at: at,
        removed_by: removed_by,
        removed_at: removed_at,
        freed_by: freed_by,
        stuck_told_at: told_at,
        owes_free: owes,
        added_reason: why,
        removed_reason: why_not,
        told_to: to
      }
    end
  end
end
