defmodule Tejente.Knowledge.Disputes.Infrastructure.EctoDisputeStore do
  @moduledoc "Disputes: open ones are found by either claim or by deadline."
  @behaviour Tejente.Knowledge.Disputes.Domain.DisputeStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.disputes WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [dispute] -> dispute
      [] -> nil
    end
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    Sql.objects(
      "SELECT data FROM knowledge.disputes WHERE network_id = $1 AND id = ANY($2)" <>
        Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def find_open_involving(reader, claim) do
    Sql.objects(
      """
      SELECT data FROM knowledge.disputes
      WHERE network_id = $1 AND open AND (claim = $2 OR against = $2) ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), claim]
    )
  end

  @impl true
  def find_open_involving_any(_reader, []), do: []

  def find_open_involving_any(reader, claims) do
    Sql.objects(
      """
      SELECT data FROM knowledge.disputes
      WHERE network_id = $1 AND open AND (claim = ANY($2) OR against = ANY($2)) ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), claims]
    )
  end

  @impl true
  def involving(_reader, []), do: []

  def involving(reader, claims) do
    Sql.objects(
      """
      SELECT data FROM knowledge.disputes
      WHERE network_id = $1 AND (claim = ANY($2) OR against = ANY($2)) ORDER BY seq
      """,
      [Sql.network(reader), claims]
    )
  end

  @impl true
  def list_due(reader, now) do
    Sql.objects(
      """
      SELECT data FROM knowledge.disputes
      WHERE network_id = $1 AND open AND escalates_at <= $2 ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), now]
    )
  end

  @impl true
  def count_open_in(reader, area) do
    [[count]] =
      Sql.rows(
        """
        SELECT count(*) FROM knowledge.disputes d
        JOIN knowledge.claims c ON c.network_id = d.network_id AND c.id = d.claim
        WHERE d.network_id = $1 AND d.open AND c.area = $2
        """,
        [Sql.network(reader), area]
      )

    count
  end

  @impl true
  def save(tx, d) do
    Sql.run(
      """
      INSERT INTO knowledge.disputes (network_id, id, claim, against, open, escalates_at, data)
      VALUES ($1, $2, $3, $4, $5, $6, $7)
      ON CONFLICT (network_id, id) DO UPDATE
      SET claim = $3, against = $4, open = $5, escalates_at = $6, data = $7
      """,
      [Sql.network(tx), d.id, d.claim, d.against, d.open, d.escalates_at, Codec.encode(d)]
    )

    :ok
  end
end
