defmodule Tejente.Knowledge.Handoffs.Infrastructure.EctoHandoffStore do
  @moduledoc "Handoffs: the object in `data`."
  @behaviour Tejente.Knowledge.Handoffs.Domain.HandoffStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.handoffs WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [handoff] -> handoff
      [] -> nil
    end
  end

  @impl true
  def list(reader),
    do:
      Sql.objects(
        "SELECT data FROM knowledge.handoffs WHERE network_id = $1 ORDER BY seq" <>
          Sql.for_update(reader),
        [Sql.network(reader)]
      )

  @impl true
  def save(tx, handoff) do
    Sql.run(
      """
      INSERT INTO knowledge.handoffs (network_id, id, data) VALUES ($1, $2, $3)
      ON CONFLICT (network_id, id) DO UPDATE SET data = $3
      """,
      [Sql.network(tx), handoff.id, Codec.encode(handoff)]
    )

    :ok
  end

  @impl true
  def delete(tx, id) do
    Sql.run("DELETE FROM knowledge.handoffs WHERE network_id = $1 AND id = $2", [
      Sql.network(tx),
      id
    ])

    :ok
  end
end
