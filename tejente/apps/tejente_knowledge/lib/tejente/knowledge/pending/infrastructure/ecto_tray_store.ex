defmodule Tejente.Knowledge.Pending.Infrastructure.EctoTrayStore do
  @moduledoc """
  The trays in `knowledge.pending_trays` and `pending_items`, and their queue `pending_changes`, which a
  trigger on `knowledge.events` fills in the transaction of each event.

  `next_by_source` holds `{"write": id, "at": instants}`. The `id` is new at each write, so every `put`
  changes the column, and a trigger empties it on any update that leaves it as it was: a write of a release
  that does not know the column can never leave instants behind that it did not compute (PF26).
  """
  @behaviour Tejente.Knowledge.Pending.Domain.TrayStore

  alias Tejente.Knowledge.Pending.Domain.{Item, Tray}
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo, Sql}

  # The channel that wakes the process of a network (`Tejente.Knowledge.Infrastructure.PendingTrays`).
  @channel "tejente_pending"
  # Keeps tray locks apart from the area locks of the unit of work.
  @lock_seed 7422
  # A rebuild reads everything that waits for a key in one transaction: it may take longer than the 15 s a
  # checkout lasts by default. The same limit as a run of the scheduler.
  @timeout 120_000

  @tray "key_id, actor_id, ready, data, due_at, verified_at, next_by_source"

  @impl true
  def note(tx, type) do
    Sql.run("INSERT INTO knowledge.pending_changes (network_id, type) VALUES ($1, $2)", [
      Sql.network(tx),
      type
    ])

    :ok
  end

  @impl true
  def get(scope, key_id) do
    "SELECT #{@tray} FROM knowledge.pending_trays WHERE network_id = $1 AND key_id = $2"
    |> Sql.rows([Sql.network(scope), key_id])
    |> Enum.map(&tray/1)
    |> List.first()
  end

  @impl true
  def list(scope) do
    "SELECT #{@tray} FROM knowledge.pending_trays WHERE network_id = $1 ORDER BY key_id"
    |> Sql.rows([Sql.network(scope)])
    |> Enum.map(&tray/1)
  end

  @impl true
  def request(scope, %Tray{} = tray) do
    network = Sql.network(scope)

    Sql.run(
      """
      INSERT INTO knowledge.pending_trays (network_id, key_id, actor_id, ready, data)
      VALUES ($1, $2, $3, false, $4)
      ON CONFLICT (network_id, key_id) DO UPDATE SET actor_id = $3, ready = false, data = $4
      """,
      [network, tray.key_id, tray.actor_id, profile(tray)]
    )

    Repo.query!("SELECT pg_notify($1, $2)", [@channel, network])
    :ok
  end

  @impl true
  def mark_stale(scope, key_id) do
    Sql.run(
      "UPDATE knowledge.pending_trays SET ready = false WHERE network_id = $1 AND key_id = $2",
      [Sql.network(scope), key_id]
    )

    :ok
  end

  @impl true
  def items(scope, key_id) do
    """
    SELECT type, object_id, area, urgency, mark FROM knowledge.pending_items
    WHERE network_id = $1 AND key_id = $2
    """
    |> Sql.rows([Sql.network(scope), key_id])
    |> Enum.map(&item/1)
  end

  @impl true
  def put(scope, %Tray{} = tray, items, types) do
    network = Sql.network(scope)

    transaction(network, fn ->
      Sql.run(
        """
        INSERT INTO knowledge.pending_trays
          (network_id, key_id, actor_id, ready, data, due_at, verified_at, next_by_source)
        VALUES ($1, $2, $3, $4, $5, $6, $7,
          CASE WHEN $8::jsonb IS NOT NULL
            THEN jsonb_build_object('write', gen_random_uuid(), 'at', $8::jsonb) END)
        ON CONFLICT (network_id, key_id)
        DO UPDATE SET actor_id = $3, ready = $4, data = $5, due_at = $6, verified_at = $7,
          next_by_source = EXCLUDED.next_by_source
        """,
        [
          network,
          tray.key_id,
          tray.actor_id,
          tray.ready,
          profile(tray),
          tray.due_at,
          tray.verified_at,
          tray.next_by_source && Codec.encode(tray.next_by_source)
        ]
      )

      replace(network, tray.key_id, items, types)
      :ok
    end)
  end

  @impl true
  def delete(scope, key_id) do
    network = Sql.network(scope)

    for table <- ~w(pending_items pending_trays) do
      Sql.run("DELETE FROM knowledge.#{table} WHERE network_id = $1 AND key_id = $2", [
        network,
        key_id
      ])
    end

    :ok
  end

  @impl true
  def lock(scope, key_id, fun) do
    network = Sql.network(scope)

    transaction(network, fn ->
      # waiting for another writer of this tray may take as long as its rebuild
      Repo.query!(
        "SELECT pg_advisory_xact_lock(hashtextextended($1 || ':' || $2, $3))::text",
        [network, key_id, @lock_seed],
        timeout: @timeout
      )

      fun.()
    end)
  end

  @impl true
  def changes(scope, limit) do
    "SELECT seq, type FROM knowledge.pending_changes WHERE network_id = $1 ORDER BY seq LIMIT $2"
    |> Sql.rows([Sql.network(scope), limit])
    |> Enum.map(fn [seq, type] -> %{seq: seq, type: type} end)
  end

  @impl true
  def drop_changes(_scope, []), do: :ok

  def drop_changes(scope, seqs) do
    Sql.run("DELETE FROM knowledge.pending_changes WHERE network_id = $1 AND seq = ANY($2)", [
      Sql.network(scope),
      seqs
    ])

    :ok
  end

  # `Tray.came_due?/2` as the database reads it
  @impl true
  def waiting?(scope, now) do
    [[waiting?]] =
      Sql.rows(
        """
        SELECT EXISTS (SELECT 1 FROM knowledge.pending_changes WHERE network_id = $1)
          OR EXISTS (
            SELECT 1 FROM knowledge.pending_trays
            WHERE network_id = $1
              AND (NOT ready OR (due_at <= $2 AND (verified_at IS NULL OR due_at > verified_at)))
          )
        """,
        [Sql.network(scope), now]
      )

    waiting?
  end

  @impl true
  def lag(scope) do
    [[seconds]] =
      Sql.rows(
        """
        SELECT coalesce(floor(extract(epoch FROM clock_timestamp() - min(at))), 0)::bigint
        FROM knowledge.pending_changes WHERE network_id = $1
        """,
        [Sql.network(scope)]
      )

    max(seconds, 0)
  end

  @impl true
  def stats(scope) do
    [[trays, waiting, items]] =
      Sql.rows(
        """
        SELECT count(*), count(*) FILTER (WHERE NOT ready),
          (SELECT count(*) FROM knowledge.pending_items WHERE network_id = $1)
        FROM knowledge.pending_trays WHERE network_id = $1
        """,
        [Sql.network(scope)]
      )

    %{trays: trays, waiting: waiting, items: items}
  end

  # One transaction for the network, or the one already open for it in this process.
  defp transaction(network, fun) do
    if Sql.in_unit_of_work?(network) do
      fun.()
    else
      {:ok, result} =
        Repo.transaction(fn -> Sql.unit_of_work(network, fun) end, timeout: @timeout)

      result
    end
  end

  defp replace(_network, _key, _items, []), do: :ok

  defp replace(network, key, items, types) do
    types = if types == :all, do: nil, else: Enum.map(types, &Atom.to_string/1)

    Sql.run(
      """
      DELETE FROM knowledge.pending_items
      WHERE network_id = $1 AND key_id = $2 AND ($3::text[] IS NULL OR type = ANY($3))
      """,
      [network, key, types]
    )

    Sql.run(
      """
      INSERT INTO knowledge.pending_items
        (network_id, key_id, type, object_id, area, since, urgency, expires_at, mark)
      SELECT $1, $2, i.*
      FROM unnest($3::text[], $4::text[], $5::text[], $6::timestamptz[], $7::text[],
                  $8::timestamptz[], $9::jsonb[]) AS i
      ON CONFLICT (network_id, key_id, type, object_id) DO NOTHING
      """,
      [
        network,
        key,
        Enum.map(items, &Atom.to_string(&1.type)),
        Enum.map(items, & &1.id),
        Enum.map(items, & &1.area),
        Enum.map(items, & &1.since),
        Enum.map(items, &Atom.to_string(&1.urgency)),
        Enum.map(items, & &1.expires_at),
        Enum.map(items, &mark/1)
      ]
    )
  end

  # The dates as the source gave them, precision included: the answer is the same from the tray.
  defp mark(item), do: Codec.encode(Map.take(item, [:covers, :since, :expires_at]))

  defp profile(%Tray{} = tray),
    do:
      Codec.encode(Map.take(tray, [:key_name, :available, :permissions, :ceiling, :fingerprint]))

  defp tray([key_id, actor_id, ready, data, due_at, verified_at, next]) do
    fields =
      data
      |> Codec.decode()
      |> Map.merge(%{
        key_id: key_id,
        actor_id: actor_id,
        ready: ready,
        due_at: due_at,
        verified_at: verified_at,
        next_by_source: next && Codec.decode(next["at"])
      })

    struct!(Tray, fields)
  end

  defp item([type, id, area, urgency, mark]) do
    %{covers: covers, since: since, expires_at: expires_at} = Codec.decode(mark)

    %Item{
      type: String.to_existing_atom(type),
      id: id,
      area: area,
      since: since,
      urgency: String.to_existing_atom(urgency),
      expires_at: expires_at,
      covers: covers
    }
  end
end
