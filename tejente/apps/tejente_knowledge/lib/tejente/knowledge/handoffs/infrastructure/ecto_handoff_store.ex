defmodule Tejente.Knowledge.Handoffs.Infrastructure.EctoHandoffStore do
  @moduledoc """
  Handoffs: the object in `data`. The sides and the end are also in columns a trigger keeps, which the list
  reads through their indexes; a row not filled yet (`expires_at` NULL) is read from `data` (PF19, ADR-146).
  """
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
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    Sql.objects(
      """
      SELECT t.data FROM unnest($2::text[]) WITH ORDINALITY AS wanted(id, n)
      JOIN knowledge.handoffs t ON t.network_id = $1 AND t.id = wanted.id
      ORDER BY wanted.n
      """ <> if(Sql.for_update(reader) == "", do: "", else: " FOR UPDATE OF t"),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def list(reader), do: list(reader, %{})

  @impl true
  def list(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.handoffs
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR sender = ANY($2) OR recipient = ANY($2)
             OR expires_at IS NULL AND (data->'f'->>'sender' = ANY($2) OR data->'f'->>'to' = ANY($2)))
        AND ($3::jsonb IS NULL OR data->'f'->'messages' @> $3)
        AND ($4::timestamptz IS NULL OR expires_at <= $4
             OR expires_at IS NULL AND (data->'f'->'expires_at'->>'$dt')::timestamptz <= $4)
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [
        Sql.network(reader),
        f[:sides],
        f[:writer] && Codec.encode([%{by: f[:writer]}]),
        f[:ended_by]
      ]
    )
  end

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
