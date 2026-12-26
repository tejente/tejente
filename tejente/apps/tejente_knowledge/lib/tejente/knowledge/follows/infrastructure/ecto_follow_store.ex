defmodule Tejente.Knowledge.Follows.Infrastructure.EctoFollowStore do
  @moduledoc """
  Workflow subscriptions and the queue of their mails (ADR-125): `knowledge.workflow_follows` and
  `knowledge.workflow_mail`, and the mails sent in `knowledge.workflow_mail_log`.
  """
  @behaviour Tejente.Knowledge.Follows.Domain.FollowStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo, Sql}

  require Logger

  @impl true
  def get(reader, id), do: reader |> find_where("id = $2", [id]) |> List.first()

  @impl true
  def find(reader, recipient, workflow_id),
    do:
      reader
      |> find_where("recipient = $2 AND workflow_id = $3", [recipient, workflow_id])
      |> List.first()

  @impl true
  def for_recipient(reader, recipient), do: find_where(reader, "recipient = $2", [recipient])

  # no row lock: it runs in every write of a case, which only reads them
  @impl true
  def for_area(reader, area),
    do:
      Sql.objects(
        "SELECT data FROM knowledge.workflow_follows WHERE network_id = $1 AND area = $2 ORDER BY seq",
        [Sql.network(reader), area]
      )

  @impl true
  def all(reader),
    do:
      Sql.objects(
        "SELECT data FROM knowledge.workflow_follows WHERE network_id = $1 ORDER BY seq",
        [Sql.network(reader)]
      )

  @impl true
  def save(tx, follow) do
    Sql.run(
      """
      INSERT INTO knowledge.workflow_follows (network_id, id, recipient, workflow_id, area, data)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, id) DO UPDATE SET data = $6
      """,
      [
        Sql.network(tx),
        follow.id,
        follow.recipient,
        follow.workflow_id,
        follow.area,
        Codec.encode(follow)
      ]
    )

    :ok
  end

  @impl true
  def remove(tx, id) do
    for {table, column} <- [{"workflow_mail", "follow_id"}, {"workflow_follows", "id"}] do
      Sql.run("DELETE FROM knowledge.#{table} WHERE network_id = $1 AND #{column} = $2", [
        Sql.network(tx),
        id
      ])
    end

    :ok
  end

  @impl true
  def remove_for_recipient(tx, recipient) do
    for table <- ~w(workflow_mail workflow_follows workflow_mail_log) do
      Sql.run("DELETE FROM knowledge.#{table} WHERE network_id = $1 AND recipient = $2", [
        Sql.network(tx),
        recipient
      ])
    end

    :ok
  end

  @impl true
  def enqueue(tx, item) do
    Sql.run(
      """
      INSERT INTO knowledge.workflow_mail (network_id, follow_id, event_id, recipient, queued_at, data)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, follow_id, event_id) DO NOTHING
      """,
      [
        Sql.network(tx),
        item.follow_id,
        item.event_id,
        item.recipient,
        item.queued_at,
        Codec.encode(item.data)
      ]
    )

    :ok
  end

  @impl true
  def waiting_recipients(reader, limit, since, per_hour) do
    """
    SELECT recipient FROM knowledge.workflow_mail
    WHERE network_id = $1 AND sent_at IS NULL AND recipient NOT IN (
      SELECT recipient FROM knowledge.workflow_mail_log
      WHERE network_id = $1 AND sent_at > $3
      GROUP BY recipient
      HAVING count(*) >= $4 AND bool_or(over_limit)
    )
    GROUP BY recipient
    ORDER BY max(tried_at) NULLS FIRST, min(seq)
    LIMIT $2
    """
    |> Sql.rows([Sql.network(reader), limit, since, per_hour])
    |> Enum.map(fn [recipient] -> recipient end)
  end

  @impl true
  def waiting(reader, recipient, limit) do
    """
    SELECT seq, follow_id, event_id, queued_at, data, tried_at FROM knowledge.workflow_mail
    WHERE network_id = $1 AND recipient = $2 AND sent_at IS NULL
    ORDER BY tried_at NULLS FIRST, seq
    LIMIT $3
    """
    |> Sql.rows([Sql.network(reader), recipient, limit])
    |> Enum.map(fn [seq, follow_id, event_id, queued_at, data, tried_at] ->
      %{
        seq: seq,
        follow_id: follow_id,
        recipient: recipient,
        event_id: event_id,
        queued_at: queued_at,
        tried_at: tried_at,
        data: Codec.decode(data)
      }
    end)
  end

  @impl true
  def waiting?(reader, follow_id) do
    [[waiting?]] =
      Sql.rows(
        """
        SELECT EXISTS (SELECT 1 FROM knowledge.workflow_mail
                       WHERE network_id = $1 AND follow_id = $2 AND sent_at IS NULL)
        """,
        [Sql.network(reader), follow_id]
      )

    waiting?
  end

  @impl true
  def mark_sent(tx, seqs, at), do: mark(tx, "sent_at", seqs, at)

  @impl true
  def mark_tried(tx, seqs, at), do: mark(tx, "tried_at", seqs, at)

  defp mark(tx, column, seqs, at) do
    Sql.run(
      "UPDATE knowledge.workflow_mail SET #{column} = $3 WHERE network_id = $1 AND seq = ANY($2)",
      [Sql.network(tx), seqs, at]
    )

    :ok
  end

  @impl true
  def drop(tx, seqs) do
    Sql.run("DELETE FROM knowledge.workflow_mail WHERE network_id = $1 AND seq = ANY($2)", [
      Sql.network(tx),
      seqs
    ])

    :ok
  end

  @impl true
  def record_mail(tx, recipient, at, over_limit?) do
    Sql.run(
      """
      INSERT INTO knowledge.workflow_mail_log (network_id, recipient, sent_at, over_limit)
      VALUES ($1, $2, $3, $4)
      """,
      [Sql.network(tx), recipient, at, over_limit?]
    )

    :ok
  end

  @impl true
  def mails_since(reader, recipient, since) do
    """
    SELECT over_limit FROM knowledge.workflow_mail_log
    WHERE network_id = $1 AND recipient = $2 AND sent_at > $3
    """
    |> Sql.rows([Sql.network(reader), recipient, since])
    |> Enum.map(fn [over_limit] -> over_limit end)
  end

  @impl true
  def purge(tx, before) do
    for {table, column} <- [{"workflow_mail", "queued_at"}, {"workflow_mail_log", "sent_at"}] do
      Sql.run("DELETE FROM knowledge.#{table} WHERE network_id = $1 AND #{column} <= $2", [
        Sql.network(tx),
        before
      ])
    end

    :ok
  end

  # A savepoint: an error of the lookup, also one of the database, leaves the transaction of the case usable.
  @impl true
  def isolated(_tx, about, fun) do
    Repo.query!("SAVEPOINT workflow_follows")

    try do
      fun.()
      Repo.query!("RELEASE SAVEPOINT workflow_follows")
    rescue
      exception ->
        Repo.query!("ROLLBACK TO SAVEPOINT workflow_follows")
        # only the kind and the ids: a message may quote what was being written
        Logger.warning(
          "workflow subscriptions not looked up: #{inspect(exception.__struct__)} (#{about})"
        )
    end

    :ok
  end

  defp find_where(reader, where, params),
    do:
      Sql.objects(
        "SELECT data FROM knowledge.workflow_follows WHERE network_id = $1 AND #{where} ORDER BY seq" <>
          Sql.for_update(reader),
        [Sql.network(reader) | params]
      )
end
