defmodule Tejente.Knowledge.Infrastructure.EventSubscriptions do
  @moduledoc """
  Webhook subscriptions of MCP events (MC7) that survive a restart: one row per subscription in
  `knowledge.event_subscriptions`, per network with Row Level Security. Plain maps in and out, so
  the web layer adapts them to its MCP library. The secret the client chose to sign deliveries is
  stored encrypted (AES-256-GCM, `config :tejente_knowledge, :event_secret_key`, 32 bytes in base64).

  The id is global (derived from principal, URL, event and arguments), so `fetch/1`, `list/0`
  and `delete/1` read across networks, as the delivery of every network is restored at start.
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

  @spec put(subscription()) :: :ok
  def put(s) do
    Sql.run(
      """
      INSERT INTO knowledge.event_subscriptions (#{@columns})
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
      ON CONFLICT (network_id, id) DO UPDATE
      SET name = $3, arguments = $4, url = $5, secret = $6, principal = $7, member_id = $8,
          cursor = $9, refresh_before = $10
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
        s.refresh_before
      ]
    )

    :ok
  end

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

  @spec delete(String.t()) :: :ok
  def delete(id) do
    with {:ok, %{network_id: network}} <- fetch(id) do
      Sql.run("DELETE FROM knowledge.event_subscriptions WHERE network_id = $1 AND id = $2", [
        network,
        id
      ])
    end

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
