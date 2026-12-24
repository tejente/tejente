defmodule Tejente.Knowledge.Infrastructure.EventSubscriptions do
  @moduledoc """
  Webhook subscriptions of MCP events (MC7) that survive a restart: one row per subscription in
  `knowledge.event_subscriptions`, per network with Row Level Security. Plain maps in and out, so
  the web layer adapts them to its MCP library. The secret the client chose to sign deliveries is
  stored encrypted (AES-256-GCM, `config :tejente_knowledge, :event_secret_key`, 32 bytes in base64).

  The id is global (derived from principal, URL, event and arguments), so `fetch/1`, `list/0`
  and `delete/1` read across networks, as the delivery of every network is restored at start.

  With several servers, one holds each row under a lease (MC26-MC29, ADR-112): `owner` is the server,
  `generation` grows each time somebody takes the row, and `lease_until` is in the time of the database.
  Writes are per network; a delivery writes with `save/2` and `delete/3`, which change nothing once the row
  is no longer its own.
  """
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @columns "network_id, id, name, arguments, url, secret, principal, member_id, cursor, refresh_before"

  @type subscription :: %{
          network_id: String.t(),
          id: String.t(),
          name: String.t(),
          arguments: map(),
          url: String.t(),
          secret: String.t(),
          principal: String.t(),
          member_id: String.t(),
          cursor: String.t() | nil,
          refresh_before: DateTime.t() | nil
        }

  @type lease :: %{owner: String.t(), generation: pos_integer()}

  @doc """
  What `events/subscribe` writes: the subscription, held by `owner` for `lease_ms`. On a row that is
  already there (and has not expired) the saved cursor stays: nothing pending is skipped.
  """
  @spec put(subscription(), String.t(), pos_integer()) :: :ok
  def put(s, owner, lease_ms) do
    Sql.run(
      """
      INSERT INTO knowledge.event_subscriptions AS s (#{@columns}, owner, generation, lease_until)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, 1, #{lease("$12")})
      ON CONFLICT (network_id, id) DO UPDATE
      SET name = $3, arguments = $4, url = $5, secret = $6, principal = $7, member_id = $8,
          cursor = CASE WHEN s.refresh_before <= now() THEN $9 ELSE COALESCE(s.cursor, $9) END,
          refresh_before = $10, owner = $11, generation = COALESCE(s.generation, 0) + 1,
          lease_until = #{lease("$12")}
      """,
      [
        s.network_id,
        s.id,
        s.name,
        Codec.encode(s.arguments),
        s.url,
        encrypt(s.secret),
        s.principal,
        s.member_id,
        s.cursor,
        s.refresh_before,
        owner,
        lease_ms
      ]
    )

    :ok
  end

  @doc "What a delivery writes: nothing unless the row is still the one `lease` took."
  @spec save(subscription(), lease()) :: :ok
  def save(s, lease) do
    Sql.run(
      """
      UPDATE knowledge.event_subscriptions SET secret = $3, cursor = $4, refresh_before = $5
      WHERE network_id = $1 AND id = $2 AND owner = $6 AND generation = $7
      """,
      [
        s.network_id,
        s.id,
        encrypt(s.secret),
        s.cursor,
        s.refresh_before,
        lease.owner,
        lease.generation
      ]
    )

    :ok
  end

  @doc """
  The rows a round of `owner` looks at: its own, those nobody holds and those whose lease ended. No
  secrets. `expired` is the subscription's own end, not the lease.
  """
  @spec candidates(String.t()) :: [map()]
  def candidates(owner) do
    """
    SELECT network_id, id, name, owner, generation, COALESCE(refresh_before <= now(), false)
    FROM knowledge.event_subscriptions
    WHERE owner IS NULL OR owner = $1 OR lease_until <= now()
    ORDER BY network_id, id
    """
    |> Sql.instance_rows([owner])
    |> Enum.map(fn [network, id, name, holder, generation, expired] ->
      %{
        network_id: network,
        id: id,
        name: name,
        owner: holder,
        generation: generation,
        expired: expired
      }
    end)
  end

  @doc "Renews every lease of `owner` in `network`; answers `{id, generation}` of each."
  @spec renew(String.t(), String.t(), pos_integer()) :: [{String.t(), pos_integer()}]
  def renew(network, owner, lease_ms) do
    """
    UPDATE knowledge.event_subscriptions SET lease_until = #{lease("$3")}
    WHERE network_id = $1 AND owner = $2 RETURNING id, generation
    """
    |> Sql.rows([network, owner, lease_ms])
    |> Enum.map(&List.to_tuple/1)
  end

  @doc "Takes those of `ids` that nobody holds; answers `{id, generation}` of each. Of two servers one gets it."
  @spec claim(String.t(), [String.t()], String.t(), pos_integer()) :: [
          {String.t(), pos_integer()}
        ]
  def claim(network, ids, owner, lease_ms) do
    """
    UPDATE knowledge.event_subscriptions
    SET owner = $2, generation = COALESCE(generation, 0) + 1, lease_until = #{lease("$3")}
    WHERE network_id = $1 AND id = ANY($4) AND (owner IS NULL OR lease_until <= now())
    RETURNING id, generation
    """
    |> Sql.rows([network, owner, lease_ms, ids])
    |> Enum.map(&List.to_tuple/1)
  end

  @doc "Takes a row whoever holds it: a subscribe or a refresh arrived here."
  @spec adopt(String.t(), String.t(), String.t(), pos_integer()) :: {:ok, pos_integer()} | :error
  def adopt(network, id, owner, lease_ms) do
    """
    UPDATE knowledge.event_subscriptions
    SET owner = $3, generation = COALESCE(generation, 0) + 1, lease_until = #{lease("$4")}
    WHERE network_id = $1 AND id = $2 RETURNING generation
    """
    |> Sql.rows([network, id, owner, lease_ms])
    |> case do
      [[generation]] -> {:ok, generation}
      [] -> :error
    end
  end

  @doc "Whether `lease` still holds the row and has not run out."
  @spec holds?(String.t(), String.t(), lease()) :: boolean()
  def holds?(network, id, lease) do
    Sql.rows(
      """
      SELECT 1 FROM knowledge.event_subscriptions
      WHERE network_id = $1 AND id = $2 AND owner = $3 AND generation = $4 AND lease_until > now()
      """,
      [network, id, lease.owner, lease.generation]
    ) != []
  end

  @doc "The row of a principal as the router needs it before a subscribe; `nil` when there is none."
  @spec state(String.t(), String.t(), String.t()) :: map() | nil
  def state(network, id, principal) do
    Sql.rows(
      """
      SELECT owner, generation, COALESCE(lease_until > now(), false),
             COALESCE(refresh_before <= now(), false)
      FROM knowledge.event_subscriptions WHERE network_id = $1 AND id = $2 AND principal = $3
      """,
      [network, id, principal]
    )
    |> case do
      [[owner, generation, live, expired]] ->
        %{owner: owner, generation: generation, live: live, expired: expired}

      [] ->
        nil
    end
  end

  @doc """
  Releases those of `held`, `{id, generation}`, that `owner` still holds as it read them: a row taken or
  subscribed again since is left alone.
  """
  @spec release(String.t(), String.t(), [{String.t(), pos_integer()}]) :: :ok
  def release(network, owner, held) do
    {ids, generations} = Enum.unzip(held)

    Sql.run(
      """
      UPDATE knowledge.event_subscriptions AS s SET owner = NULL, lease_until = NULL
      FROM unnest($3::text[], $4::bigint[]) AS held(id, generation)
      WHERE s.network_id = $1 AND s.owner = $2 AND s.id = held.id AND s.generation = held.generation
      """,
      [network, owner, ids, generations]
    )

    :ok
  end

  @doc "Releases every row of `owner` in `network`, for another server to take at once."
  @spec release(String.t(), String.t()) :: :ok
  def release(network, owner) do
    Sql.run(
      """
      UPDATE knowledge.event_subscriptions SET owner = NULL, lease_until = NULL
      WHERE network_id = $1 AND owner = $2
      """,
      [network, owner]
    )

    :ok
  end

  # the time of the database, never that of a server
  defp lease(param), do: "now() + #{param}::bigint * interval '1 millisecond'"

  @spec fetch(String.t()) :: {:ok, subscription()} | :error
  def fetch(id) do
    case Sql.instance_rows(
           "SELECT #{@columns} FROM knowledge.event_subscriptions WHERE id = $1",
           [id]
         ) do
      [row] -> {:ok, build(row)}
      [] -> :error
    end
  end

  @spec list() :: [subscription()]
  def list do
    "SELECT #{@columns} FROM knowledge.event_subscriptions ORDER BY network_id, id"
    |> Sql.instance_rows([])
    |> Enum.map(&build/1)
  end

  @doc "Removes the subscription, whoever holds it (`events/unsubscribe` and the end of a row nobody delivers)."
  @spec delete(String.t()) :: :ok
  def delete(id) do
    with {:ok, %{network_id: network, principal: principal}} <- fetch(id) do
      delete(network, id, {:principal, principal})
    end

    :ok
  end

  @doc """
  Removes the row of `network` if it is the one of `{:principal, principal}`, still held by
  `{:lease, lease}`, or past its own end (`:expired`).
  """
  @spec delete(String.t(), String.t(), {:principal, String.t()} | {:lease, lease()} | :expired) ::
          :ok
  def delete(network, id, guard) do
    {condition, params} =
      case guard do
        {:principal, principal} -> {"principal = $3", [principal]}
        {:lease, lease} -> {"owner = $3 AND generation = $4", [lease.owner, lease.generation]}
        :expired -> {"refresh_before <= now()", []}
      end

    Sql.run(
      "DELETE FROM knowledge.event_subscriptions WHERE network_id = $1 AND id = $2 AND " <>
        condition,
      [network, id | params]
    )

    :ok
  end

  defp build([
         network,
         id,
         name,
         arguments,
         url,
         secret,
         principal,
         member,
         cursor,
         refresh_before
       ]) do
    %{
      network_id: network,
      id: id,
      name: name,
      arguments: Codec.decode(arguments),
      url: url,
      secret: decrypt(secret),
      principal: principal,
      member_id: member,
      cursor: cursor,
      refresh_before: refresh_before
    }
  end

  # -- the secret ------------------------------------------------------------------

  defp encrypt(plain) do
    iv = :crypto.strong_rand_bytes(12)

    {cipher, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key(), iv, plain, "event_subscriptions", true)

    iv <> tag <> cipher
  end

  defp decrypt(<<iv::binary-12, tag::binary-16, cipher::binary>>),
    do:
      :crypto.crypto_one_time_aead(
        :aes_256_gcm,
        key(),
        iv,
        cipher,
        "event_subscriptions",
        tag,
        false
      )

  defp key,
    do: :tejente_knowledge |> Application.fetch_env!(:event_secret_key) |> Base.decode64!()
end
