defmodule Tejente.Knowledge.Shared.Infrastructure.EctoNoticeOutbox do
  @moduledoc """
  Notices written with their effects, delivered later as one digest per
  recipient (ADR-009). Not the framework event outbox.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.OutboxStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def enqueue(tx, item) do
    Sql.run(
      "INSERT INTO knowledge.notice_outbox (network_id, id, data) VALUES ($1, $2, $3)",
      [Sql.network(tx), item.id, Codec.encode(item)]
    )

    :ok
  end

  @impl true
  def pending(scope, limit) do
    Sql.objects(
      """
      SELECT data FROM knowledge.notice_outbox
      WHERE network_id = $1 AND delivered_at IS NULL ORDER BY seq LIMIT $2
      """,
      [Sql.network(scope), limit]
    )
  end

  # asked only when a decision is undone: a read of the notices of the network is enough
  @impl true
  def of_events(scope, events) do
    Sql.objects(
      """
      SELECT data FROM knowledge.notice_outbox
      WHERE network_id = $1 AND data #>> '{$am,event,$am,id}' = ANY($2) ORDER BY seq
      """,
      [Sql.network(scope), events]
    )
  end

  @impl true
  def mark_delivered(scope, ids) do
    Sql.run(
      """
      UPDATE knowledge.notice_outbox SET delivered_at = now()
      WHERE network_id = $1 AND id = ANY($2) AND delivered_at IS NULL
      """,
      [Sql.network(scope), ids]
    )

    :ok
  end
end
