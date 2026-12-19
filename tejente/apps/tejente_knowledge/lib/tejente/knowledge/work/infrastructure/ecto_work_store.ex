defmodule Tejente.Knowledge.Work.Infrastructure.EctoWorkStore do
  @moduledoc "Work: the object in `data`, the area and the state beside it to filter."
  @behaviour Tejente.Knowledge.Work.Domain.WorkStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.work_items WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [work] -> work
      [] -> nil
    end
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    Sql.objects(
      "SELECT data FROM knowledge.work_items WHERE network_id = $1 AND id = ANY($2)" <>
        Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def list(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.work_items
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
      INSERT INTO knowledge.work_items (network_id, id, area, state, data)
      VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $3, state = $4, data = $5
      """,
      [Sql.network(tx), work.id, work.area, Atom.to_string(work.state), Codec.encode(work)]
    )

    :ok
  end
end
