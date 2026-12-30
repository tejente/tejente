defmodule Tejente.Knowledge.Documents.Infrastructure.EctoDocumentStore do
  @moduledoc "Documents in custody: the object in `data`, filter columns beside it."
  @behaviour Tejente.Knowledge.Documents.Domain.DocumentStore

  alias Tejente.Knowledge.Documents.Domain.DocumentRow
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

  # One expansion of `data` for all the fields read of it. `description` and `downloads` only when asked:
  # they are most of what a document weighs.
  @impl true
  def list_rows(reader, f) do
    rows =
      Sql.rows(
        """
        SELECT d.seq, d.id, d.area, d.status, x.title, x.depositor, x.restricted, x.share_with,
               x.retain_until, x.tags, x.versions, CASE WHEN $3 THEN x.description END,
               CASE WHEN $4 THEN x.downloads END
        FROM knowledge.documents d
        CROSS JOIN LATERAL jsonb_to_record(d.data->'f') AS x(
          title text, depositor text, restricted boolean, share_with jsonb, retain_until jsonb,
          tags jsonb, versions jsonb, description text, downloads jsonb)
        WHERE d.network_id = $1 AND ($2::text IS NULL OR d.area = $2) AND d.status <> 'retired'
        """,
        [Sql.network(reader), f[:area], f[:description] == true, f[:downloads] == true]
      )

    rows |> Enum.sort_by(&hd/1) |> Enum.map(&row(&1, f))
  end

  defp row([_seq, id, area, status, title, depositor, restricted, shares, until, tags | rest], f) do
    [versions, description, downloads] = rest
    asked = %{description: description, downloads: Codec.decode(downloads) || []}

    struct!(
      DocumentRow,
      Map.merge(
        %{
          id: id,
          area: area,
          status: String.to_existing_atom(status),
          title: title,
          depositor: depositor,
          restricted: restricted == true,
          share_with: Codec.decode(shares) || [],
          retain_until: Codec.decode(until),
          tags: Codec.decode(tags) || [],
          versions: Codec.decode(versions) || []
        },
        Map.take(asked, for({field, true} <- f, field in [:description, :downloads], do: field))
      )
    )
  end

  @impl true
  def count_active(reader, area) do
    [[count]] =
      Sql.rows(
        "SELECT count(*) FROM knowledge.documents WHERE network_id = $1 AND area = $2 AND status = 'active'",
        [Sql.network(reader), area]
      )

    count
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
