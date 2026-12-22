defmodule Tejente.Knowledge.Documents.Infrastructure.EctoFragmentStore do
  @moduledoc "Fragments of ingested documents: one row per segment of each version."
  @behaviour Tejente.Knowledge.Documents.Domain.FragmentStore

  alias Tejente.Knowledge.Documents.Domain.Fragment
  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  @columns "id, document_id, version, position, area, text, text_hash, version_sha256, vector_id, page"

  @impl true
  def list_document(reader, document_id) do
    Sql.rows(
      """
      SELECT #{@columns} FROM knowledge.document_fragments
      WHERE network_id = $1 AND document_id = $2
      ORDER BY version, position
      """ <> Sql.for_update(reader),
      [Sql.network(reader), document_id]
    )
    |> Enum.map(&row/1)
  end

  @impl true
  def list_version(reader, document_id, version) do
    Sql.rows(
      """
      SELECT #{@columns} FROM knowledge.document_fragments
      WHERE network_id = $1 AND document_id = $2 AND version = $3
      ORDER BY position
      """ <> Sql.for_update(reader),
      [Sql.network(reader), document_id, version]
    )
    |> Enum.map(&row/1)
  end

  @impl true
  def save_all(tx, fragments) do
    for f <- fragments do
      Sql.run(
        """
        INSERT INTO knowledge.document_fragments
          (network_id, id, document_id, version, position, area, text, text_hash, version_sha256, vector_id,
           page)
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
        ON CONFLICT (network_id, id) DO UPDATE
        SET area = $6, text = $7, text_hash = $8, version_sha256 = $9, vector_id = $10, page = $11
        """,
        [
          Sql.network(tx),
          f.id,
          f.document_id,
          f.version,
          f.position,
          f.area,
          f.text,
          f.text_hash,
          f.version_sha256,
          f.vector_id,
          f.page
        ]
      )
    end

    :ok
  end

  @impl true
  def delete_document(tx, document_id) do
    removed = list_document(tx, document_id)

    if removed != [] do
      Sql.run(
        "DELETE FROM knowledge.claim_fragments WHERE network_id = $1 AND fragment_id = ANY($2)",
        [Sql.network(tx), Enum.map(removed, & &1.id)]
      )
    end

    Sql.run(
      "DELETE FROM knowledge.document_fragments WHERE network_id = $1 AND document_id = $2",
      [
        Sql.network(tx),
        document_id
      ]
    )

    removed
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    Sql.rows(
      """
      SELECT #{@columns} FROM knowledge.document_fragments
      WHERE network_id = $1 AND id = ANY($2)
      ORDER BY document_id, version, position
      """ <> Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
    |> Enum.map(&row/1)
  end

  @impl true
  def by_vector_ids(_reader, []), do: []

  def by_vector_ids(reader, vector_ids) do
    Sql.rows(
      """
      SELECT #{@columns} FROM knowledge.document_fragments
      WHERE network_id = $1 AND vector_id = ANY($2)
      ORDER BY document_id, version DESC, position
      """ <> Sql.for_update(reader),
      [Sql.network(reader), vector_ids]
    )
    |> Enum.map(&row/1)
  end

  @impl true
  def link(tx, claim_id, fragment_id, excerpt \\ nil) do
    Sql.run(
      """
      INSERT INTO knowledge.claim_fragments (network_id, claim_id, fragment_id, excerpt)
      VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING
      """,
      [Sql.network(tx), claim_id, fragment_id, excerpt]
    )

    :ok
  end

  @impl true
  def excerpts(reader, claim_id) do
    Sql.rows(
      """
      SELECT fragment_id, excerpt FROM knowledge.claim_fragments
      WHERE network_id = $1 AND claim_id = $2
      """,
      [Sql.network(reader), claim_id]
    )
    |> Map.new(fn [fragment_id, excerpt] -> {fragment_id, excerpt} end)
  end

  @impl true
  def linked(reader, claim_id) do
    Sql.rows(
      """
      SELECT #{prefixed()} FROM knowledge.document_fragments f
      JOIN knowledge.claim_fragments l
        ON l.network_id = f.network_id AND l.fragment_id = f.id
      WHERE l.network_id = $1 AND l.claim_id = $2
      ORDER BY f.document_id, f.version, f.position
      """,
      [Sql.network(reader), claim_id]
    )
    |> Enum.map(&row/1)
  end

  @impl true
  def claims_of(_reader, []), do: %{}

  def claims_of(reader, fragment_ids) do
    Sql.rows(
      """
      SELECT fragment_id, claim_id FROM knowledge.claim_fragments
      WHERE network_id = $1 AND fragment_id = ANY($2)
      ORDER BY claim_id
      """,
      [Sql.network(reader), fragment_ids]
    )
    |> Enum.group_by(&hd/1, &List.last/1)
  end

  defp prefixed, do: @columns |> String.split(", ") |> Enum.map_join(", ", &("f." <> &1))

  defp row([id, document_id, version, position, area, text, text_hash, sha, vector_id, page]) do
    %Fragment{
      id: id,
      document_id: document_id,
      version: version,
      position: position,
      area: area,
      text: text,
      text_hash: text_hash,
      version_sha256: sha,
      vector_id: vector_id,
      page: page
    }
  end
end
