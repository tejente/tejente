defmodule Tejente.Knowledge.Documents.Infrastructure.EctoDocumentStore do
  @moduledoc "Documents in custody: the object in `data`, filter columns beside it."
  @behaviour Tejente.Knowledge.Documents.Domain.DocumentStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.documents WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [document] -> document
      [] -> nil
    end
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    Sql.objects(
      "SELECT data FROM knowledge.documents WHERE network_id = $1 AND id = ANY($2)" <>
        Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def list(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.documents
      WHERE network_id = $1 AND ($2::text IS NULL OR area = $2)
        AND ($3::jsonb IS NULL OR data->'f'->'versions' @> $3)
        AND ($4::timestamptz IS NULL
             OR status = 'active' AND (data->'f'->'retain_until'->>'$dt')::timestamptz <= $4)
        AND ($5::jsonb IS NULL OR data->'f'->'versions' @> $5)
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [
        Sql.network(reader),
        f[:area],
        f[:vault_ref] && Codec.encode([%{vault_ref: f[:vault_ref]}]),
        f[:retained_until],
        f[:sha256] && Codec.encode([%{sha256: f[:sha256]}])
      ]
    )
  end

  @impl true
  def save(tx, document) do
    Sql.run(
      """
      INSERT INTO knowledge.documents (network_id, id, area, status, data)
      VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $3, status = $4, data = $5
      """,
      [
        Sql.network(tx),
        document.id,
        document.area,
        Atom.to_string(document.status),
        Codec.encode(document)
      ]
    )

    :ok
  end
end
