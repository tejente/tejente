defmodule Tejente.Knowledge.Secrets.Infrastructure.EctoSecretRequestStore do
  @moduledoc """
  Requested secrets on Postgres (ADR-104): columns, so that one statement stores the first paste and one hands
  the text over and deletes it. Constraints hold what each state may keep.
  """
  @behaviour Tejente.Knowledge.Secrets.Domain.SecretRequestStore

  alias Tejente.Knowledge.Secrets.Domain.SecretRequest
  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  @columns "id, owner, owner_user_id, channel, subject, recipient_email, pin_required, token_hash, ciphertext, iv, state, created_at, expires_at, pasted_at, closed_at"

  @impl true
  def insert(tx, %SecretRequest{} = r) do
    Sql.run(
      """
      INSERT INTO knowledge.secret_requests (network_id, #{@columns})
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16)
      """,
      [
        Sql.network(tx),
        r.id,
        r.owner,
        r.owner_user_id,
        r.channel,
        r.subject,
        r.recipient_email,
        r.pin_required,
        r.token_hash,
        r.ciphertext,
        r.iv,
        Atom.to_string(r.state),
        r.created_at,
        r.expires_at,
        r.pasted_at,
        r.closed_at
      ]
    )

    :ok
  end

  @impl true
  def get(reader, id) do
    case select(reader, "id = $2" <> Sql.for_update(reader), [id]) do
      [request] -> request
      [] -> nil
    end
  end

  @impl true
  def find(reader, token_hash, now) do
    where = "token_hash = $2 AND state = 'waiting' AND expires_at > $3" <> Sql.for_update(reader)

    case select(reader, where, [token_hash, now]) do
      [request] -> request
      [] -> nil
    end
  end

  @impl true
  def list(reader, owner, owner_user_id),
    do:
      select(reader, "owner = $2 AND owner_user_id = $3 ORDER BY seq DESC", [owner, owner_user_id])

  @impl true
  def due(reader, now),
    do: select(reader, "state IN ('waiting', 'pasted') AND expires_at <= $2 ORDER BY seq", [now])

  defp select(reader, where, params) do
    "SELECT #{@columns} FROM knowledge.secret_requests WHERE network_id = $1 AND #{where}"
    |> Sql.rows([Sql.network(reader) | params])
    |> Enum.map(&request/1)
  end

  @impl true
  def paste(tx, id, %{ciphertext: ciphertext, iv: iv}, now) do
    case Sql.run(
           """
           UPDATE knowledge.secret_requests
           SET state = 'pasted', ciphertext = $3, iv = $4, token_hash = NULL, pasted_at = $5
           WHERE network_id = $1 AND id = $2 AND state = 'waiting' AND expires_at > $5
           """,
           [Sql.network(tx), id, ciphertext, iv, now]
         ) do
      1 -> :ok
      0 -> :gone
    end
  end

  # The row is locked and read, and emptied, in one statement, as a sent secret is.
  @impl true
  def take(tx, id, now) do
    case Sql.rows(
           """
           WITH content AS (
             SELECT network_id, id, ciphertext, iv FROM knowledge.secret_requests
             WHERE network_id = $1 AND id = $2 AND state = 'pasted' AND expires_at > $3
             FOR UPDATE
           )
           UPDATE knowledge.secret_requests r
           SET state = 'revealed', ciphertext = NULL, iv = NULL, closed_at = $3
           FROM content
           WHERE r.network_id = content.network_id AND r.id = content.id
           RETURNING content.ciphertext, content.iv
           """,
           [Sql.network(tx), id, now]
         ) do
      [[ciphertext, iv]] -> {:ok, %{ciphertext: ciphertext, iv: iv}}
      [] -> :gone
    end
  end

  @impl true
  def close(tx, id, state, now) when state in [:cancelled, :expired] do
    past = if state == :cancelled, do: "expires_at > $4", else: "expires_at <= $4"

    case Sql.run(
           """
           UPDATE knowledge.secret_requests
           SET state = $3, ciphertext = NULL, iv = NULL, token_hash = NULL, closed_at = $4
           WHERE network_id = $1 AND id = $2 AND state IN ('waiting', 'pasted') AND #{past}
           """,
           [Sql.network(tx), id, Atom.to_string(state), now]
         ) do
      1 -> :ok
      0 -> :gone
    end
  end

  # every state named here: the node that reads a row may not have loaded any other module that names it
  defp state("waiting"), do: :waiting
  defp state("pasted"), do: :pasted
  defp state("revealed"), do: :revealed
  defp state("cancelled"), do: :cancelled
  defp state("expired"), do: :expired

  defp request([
         id,
         owner,
         owner_user_id,
         channel,
         subject,
         email,
         pin_required,
         token_hash,
         ciphertext,
         iv,
         state,
         created_at,
         expires_at,
         pasted_at,
         closed_at
       ]) do
    %SecretRequest{
      id: id,
      owner: owner,
      owner_user_id: owner_user_id,
      channel: channel,
      subject: subject,
      recipient_email: email,
      pin_required: pin_required,
      token_hash: token_hash,
      ciphertext: ciphertext,
      iv: iv,
      state: state(state),
      created_at: created_at,
      expires_at: expires_at,
      pasted_at: pasted_at,
      closed_at: closed_at
    }
  end
end
