defmodule Tejente.Knowledge.Cases.Infrastructure.EctoCaseStore do
  @moduledoc "Cases: the object in `data`, the area, workflow and state beside it to filter."
  @behaviour Tejente.Knowledge.Cases.Domain.CaseStore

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
    Sql.objects(
      """
      SELECT data FROM knowledge.cases
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text[] IS NULL OR state = ANY($3))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [
        Sql.network(reader),
        filter[:areas],
        filter[:states] && Enum.map(filter[:states], &Atom.to_string/1)
      ]
    )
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
