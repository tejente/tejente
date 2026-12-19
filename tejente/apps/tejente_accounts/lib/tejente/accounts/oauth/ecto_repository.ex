defmodule Tejente.Accounts.OAuth.EctoRepository do
  @moduledoc "PINs and connections in the `accounts` schema."
  @behaviour Tejente.Accounts.OAuth.Repository

  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @pin_columns "id, email, user_id, network_id, client_name, scopes, salt, pin_hash, attempts, expires_at"

  @impl true
  def insert_pin(pin) do
    Repo.query!(
      """
      INSERT INTO accounts.oauth_pins
        (id, email, user_id, network_id, client_name, scopes, salt, pin_hash, ip_hash, expires_at, inserted_at)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
      """,
      [
        uuid(pin.id),
        pin.email,
        uuid(pin.user_id),
        pin.network_id,
        pin.client_name,
        pin.scopes,
        pin.salt,
        pin.pin_hash,
        pin.ip_hash,
        pin.expires_at,
        pin.inserted_at
      ]
    )

    :ok
  end

  @impl true
  def count_pins(:email, email, since), do: count("email", email, since)
  def count_pins(:ip_hash, ip_hash, since), do: count("ip_hash", ip_hash, since)

  defp count(column, value, since) do
    %{rows: [[n]]} =
      Repo.query!(
        "SELECT count(*) FROM accounts.oauth_pins WHERE #{column} = $1 AND inserted_at >= $2",
        [value, since]
      )

    n
  end

  @impl true
  def claim_attempt(id, now, max) do
    case Repo.query!(
           """
           UPDATE accounts.oauth_pins SET attempts = attempts + 1
           WHERE id = $1 AND used_at IS NULL AND expires_at > $2 AND attempts < $3
           RETURNING #{@pin_columns}
           """,
           [uuid(id), now, max]
         ) do
      %{rows: [row]} -> {:ok, pin(row)}
      %{rows: []} -> :error
    end
  end

  @impl true
  def mark_used(id, now) do
    case Repo.query!(
           "UPDATE accounts.oauth_pins SET used_at = $2 WHERE id = $1 AND used_at IS NULL",
           [uuid(id), now]
         ) do
      %{num_rows: 1} -> :ok
      %{num_rows: 0} -> :error
    end
  end

  @impl true
  def insert_connection(connection) do
    Repo.query!(
      """
      INSERT INTO accounts.oauth_connections
        (id, user_id, network_id, client_id, client_name, scopes, via, inserted_at)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
      """,
      [
        uuid(connection.id),
        uuid(connection.user_id),
        connection.network_id,
        connection.client_id,
        connection.client_name,
        connection.scopes,
        connection.via,
        connection.inserted_at
      ]
    )

    :ok
  end

  @impl true
  def active_connection(user_id, network, client_id) do
    case Repo.query!(
           """
           SELECT id, client_name, scopes FROM accounts.oauth_connections
           WHERE user_id = $1 AND network_id = $2 AND client_id = $3 AND revoked_at IS NULL
           ORDER BY inserted_at DESC LIMIT 1
           """,
           [uuid(user_id), network, client_id]
         ) do
      %{rows: [[id, name, scopes]]} ->
        %{id: Ecto.UUID.load!(id), client_name: name, scopes: scopes}

      %{rows: []} ->
        nil
    end
  end

  @impl true
  def touch_connection(id, now) do
    Repo.query!("UPDATE accounts.oauth_connections SET last_used_at = $2 WHERE id = $1", [
      uuid(id),
      now
    ])

    :ok
  end

  @impl true
  def list_connections(user_id, network) do
    Repo.query!(
      """
      SELECT id, client_id, client_name, scopes, via, inserted_at, last_used_at, revoked_at
      FROM accounts.oauth_connections
      WHERE user_id = $1 AND network_id = $2
      ORDER BY inserted_at DESC
      """,
      [uuid(user_id), network]
    ).rows
    |> Enum.map(&connection/1)
  end

  @impl true
  def list_network_connections(network) do
    Repo.query!(
      """
      SELECT id, client_id, client_name, scopes, via, inserted_at, last_used_at, revoked_at, user_id
      FROM accounts.oauth_connections
      WHERE network_id = $1 AND revoked_at IS NULL
      ORDER BY inserted_at DESC
      """,
      [network]
    ).rows
    |> Enum.map(fn row ->
      user = List.last(row)
      row |> Enum.take(8) |> connection() |> Map.put(:user_id, Ecto.UUID.load!(user))
    end)
  end

  @impl true
  def get_network_connection(id, network) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %{rows: [[_, _, _, _, _, _, _, _, user] = row]} <-
           Repo.query!(
             """
             SELECT id, client_id, client_name, scopes, via, inserted_at, last_used_at, revoked_at, user_id
             FROM accounts.oauth_connections WHERE id = $1 AND network_id = $2
             """,
             [uuid(uuid), network]
           ) do
      row
      |> Enum.take(8)
      |> connection()
      |> Map.merge(%{user_id: Ecto.UUID.load!(user), network_id: network})
    else
      _ -> nil
    end
  end

  @impl true
  def live_agents(user_id) do
    Repo.query!(
      """
      SELECT DISTINCT network_id, client_id FROM accounts.oauth_connections
      WHERE user_id = $1 AND revoked_at IS NULL
      """,
      [uuid(user_id)]
    ).rows
    |> Enum.map(fn [network, client] -> %{network_id: network, client_id: client} end)
  end

  @impl true
  def get_connection(id, user_id) do
    case Repo.query!(
           """
           SELECT id, client_id, client_name, scopes, via, inserted_at, last_used_at, revoked_at, network_id
           FROM accounts.oauth_connections WHERE id = $1 AND user_id = $2
           """,
           [uuid(id), uuid(user_id)]
         ) do
      %{rows: [[_, _, _, _, _, _, _, _, network] = row]} ->
        row |> Enum.take(8) |> connection() |> Map.put(:network_id, network)

      %{rows: []} ->
        nil
    end
  end

  @impl true
  def revoke_connections(user_id, network, client_id, now) do
    %{num_rows: n} =
      Repo.query!(
        """
        UPDATE accounts.oauth_connections SET revoked_at = $4
        WHERE user_id = $1 AND network_id = $2 AND client_id = $3 AND revoked_at IS NULL
        """,
        [uuid(user_id), network, client_id, now]
      )

    n
  end

  defp connection([id, client_id, name, scopes, via, inserted_at, last_used_at, revoked_at]) do
    %{
      id: Ecto.UUID.load!(id),
      client_id: client_id,
      client_name: name,
      scopes: scopes,
      via: via,
      inserted_at: utc(inserted_at),
      last_used_at: utc(last_used_at),
      revoked_at: utc(revoked_at)
    }
  end

  # `timestamp` columns come back without a zone; they are written in UTC.
  defp utc(nil), do: nil
  defp utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
  defp utc(%DateTime{} = at), do: at

  defp pin([id, email, user_id, network, client, scopes, salt, hash, attempts, expires_at]) do
    %{
      id: Ecto.UUID.load!(id),
      email: email,
      user_id: Ecto.UUID.load!(user_id),
      network_id: network,
      client_name: client,
      scopes: scopes,
      salt: salt,
      pin_hash: hash,
      attempts: attempts,
      expires_at: expires_at
    }
  end

  defp uuid(value), do: Ecto.UUID.dump!(value)
end
