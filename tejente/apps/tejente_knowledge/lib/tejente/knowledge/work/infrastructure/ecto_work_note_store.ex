defmodule Tejente.Knowledge.Work.Infrastructure.EctoWorkNoteStore do
  @moduledoc "The notes of the works in `knowledge.work_notes`, all in columns."
  @behaviour Tejente.Knowledge.Work.Domain.WorkNoteStore

  alias Tejente.Knowledge.Shared.Infrastructure.Sql
  alias Tejente.Knowledge.Work.Domain.WorkNote

  @columns "id, work_id, n, author, agent, text, at, removed_by, removed_at"
  @select "SELECT #{@columns} FROM knowledge.work_notes"

  @impl true
  def add(tx, %WorkNote{} = note) do
    Sql.run(
      """
      INSERT INTO knowledge.work_notes (network_id, #{@columns})
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
      """,
      [
        Sql.network(tx),
        note.id,
        note.work_id,
        note.n,
        note.author,
        note.agent,
        note.text,
        note.at,
        note.removed_by,
        note.removed_at
      ]
    )

    :ok
  end

  @impl true
  def get(reader, work_id, id) do
    case load(
           @select <>
             " WHERE network_id = $1 AND work_id = $2 AND id = $3" <> Sql.for_update(reader),
           [Sql.network(reader), work_id, id]
         ) do
      [note] -> note
      [] -> nil
    end
  end

  @impl true
  def count(reader, work_id) do
    [[count]] =
      Sql.rows(
        "SELECT count(*) FROM knowledge.work_notes WHERE network_id = $1 AND work_id = $2",
        [Sql.network(reader), work_id]
      )

    count
  end

  @impl true
  def page(reader, work_id, before, limit) do
    load(
      @select <>
        """
         WHERE network_id = $1 AND work_id = $2 AND ($3::integer IS NULL OR n < $3)
        ORDER BY n DESC LIMIT $4
        """,
      [Sql.network(reader), work_id, before, limit]
    )
  end

  @impl true
  def remove(tx, id, by, at) do
    Sql.run(
      """
      UPDATE knowledge.work_notes SET text = NULL, removed_by = $3, removed_at = $4
       WHERE network_id = $1 AND id = $2
      """,
      [Sql.network(tx), id, by, at]
    )

    :ok
  end

  defp load(sql, params) do
    for [id, work_id, n, author, agent, text, at, removed_by, removed_at] <- Sql.rows(sql, params) do
      %WorkNote{
        id: id,
        work_id: work_id,
        n: n,
        author: author,
        agent: agent,
        text: text,
        at: at,
        removed_by: removed_by,
        removed_at: removed_at
      }
    end
  end
end
