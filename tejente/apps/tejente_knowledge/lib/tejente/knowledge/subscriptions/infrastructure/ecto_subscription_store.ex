defmodule Tejente.Knowledge.Subscriptions.Infrastructure.EctoSubscriptionStore do
  @moduledoc """
  Subscriptions (ADR-012). Query subscriptions keep
  their vector in a `vector` column and are matched by an exact scan: there are
  few and every one over the threshold is needed. `target_key` says when two
  targets are "the same" (a query counts by text and areas, not by vector).
  """
  @behaviour Tejente.Knowledge.Subscriptions.Domain.SubscriptionStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id), do: reader |> find("id = $2", [id]) |> List.first()

  @impl true
  def for_claim(reader, claim), do: find(reader, "claim = $2", [claim])

  @impl true
  def for_area(reader, area), do: find(reader, "area = $2", [area])

  @impl true
  def for_recipient(reader, recipient), do: find(reader, "recipient = $2", [recipient])

  @impl true
  def near_queries(reader, vector, min_score) do
    find(
      reader,
      "query_vector IS NOT NULL AND 1 - (query_vector <=> $2::text::vector) >= $3",
      [Sql.vector(vector), min_score]
    )
  end

  @impl true
  def find_same(reader, recipient, target),
    do:
      reader
      |> find("recipient = $2 AND target_key = $3", [recipient, key(target)])
      |> List.first()

  @impl true
  def save(tx, sub) do
    t = sub.target

    Sql.run(
      """
      INSERT INTO knowledge.subscriptions
        (network_id, id, recipient, claim, area, target_key, query_vector, until, data)
      VALUES ($1, $2, $3, $4, $5, $6, $7::text::vector, $8, $9)
      ON CONFLICT (network_id, id) DO UPDATE
      SET recipient = $3, claim = $4, area = $5, target_key = $6, query_vector = $7::text::vector,
          until = $8, data = $9
      """,
      [
        Sql.network(tx),
        sub.id,
        sub.recipient,
        t[:claim],
        t[:area],
        key(t),
        t[:query] && Sql.vector(t.vector),
        sub.until,
        Codec.encode(sub)
      ]
    )

    :ok
  end

  @impl true
  def remove(tx, id) do
    Sql.run("DELETE FROM knowledge.subscriptions WHERE network_id = $1 AND id = $2", [
      Sql.network(tx),
      id
    ])

    :ok
  end

  @impl true
  def remove_for_recipient(tx, recipient) do
    Sql.run("DELETE FROM knowledge.subscriptions WHERE network_id = $1 AND recipient = $2", [
      Sql.network(tx),
      recipient
    ])
  end

  @impl true
  def remove_expired(tx, now) do
    Sql.run("DELETE FROM knowledge.subscriptions WHERE network_id = $1 AND until <= $2", [
      Sql.network(tx),
      now
    ])
  end

  defp find(reader, where, params) do
    Sql.objects(
      "SELECT data FROM knowledge.subscriptions WHERE network_id = $1 AND #{where} ORDER BY seq" <>
        Sql.for_update(reader),
      [Sql.network(reader) | params]
    )
  end

  defp key(%{claim: claim}), do: encode_key({:claim, claim})
  defp key(%{query: query} = t), do: encode_key({:query, query, t[:areas] || []})
  defp key(%{area: area} = t), do: encode_key({:area, area, t[:tag]})

  defp encode_key(term), do: term |> Codec.encode() |> Jason.encode!()
end
