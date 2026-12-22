defmodule Tejente.Knowledge.Secrets.Infrastructure.EctoSecretStore do
  @moduledoc """
  One-time secrets on Postgres (ADR-103): columns, not an encoded object, so that one statement both hands the
  content over and deletes it. A closed secret keeps no ciphertext, IV or token hash (a constraint holds it).
  """
  @behaviour Tejente.Knowledge.Secrets.Domain.SecretStore

  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  @columns "id, owner, owner_user_id, channel, subject, recipient_email, token_hash, ciphertext, iv, state, created_at, expires_at, closed_at"

  @impl true
  def insert(tx, %Secret{} = s) do
    Sql.run(
      """
      INSERT INTO knowledge.secrets (network_id, #{@columns})
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
      """,
      [
        Sql.network(tx),
        s.id,
        s.owner,
        s.owner_user_id,
        s.channel,
        s.subject,
        s.recipient_email,
        s.token_hash,
        s.ciphertext,
        s.iv,
        Atom.to_string(s.state),
        s.created_at,
        s.expires_at,
        s.closed_at
      ]
    )

    :ok
  end

  @impl true
  def get(reader, id),
    do: one(reader, "id = $2", [id])

  @impl true
  def find(reader, token_hash, now),
    do:
      one(reader, "token_hash = $2 AND state = 'pending' AND expires_at > $3", [token_hash, now])

  defp one(reader, where, params) do
    case select(reader, where <> Sql.for_update(reader), params) do
      [secret] -> secret
      [] -> nil
    end
  end

  @impl true
  def list(reader, owner), do: select(reader, "owner = $2 ORDER BY seq DESC", [owner])

  @impl true
  def due(reader, now),
    do: select(reader, "state = 'pending' AND expires_at <= $2 ORDER BY seq", [now])

  defp select(reader, where, params) do
    "SELECT #{@columns} FROM knowledge.secrets WHERE network_id = $1 AND #{where}"
    |> Sql.rows([Sql.network(reader) | params])
    |> Enum.map(&secret/1)
  end

  # The row is locked and read, and emptied, in one statement: a second reader waits, finds it no longer
  # pending and gets no row.
  @impl true
  def take(tx, id, now) do
    case Sql.rows(
           """
           WITH content AS (
             SELECT network_id, id, ciphertext, iv FROM knowledge.secrets
             WHERE network_id = $1 AND id = $2 AND state = 'pending' AND expires_at > $3
             FOR UPDATE
           )
           UPDATE knowledge.secrets s
           SET state = 'collected', ciphertext = NULL, iv = NULL, token_hash = NULL, closed_at = $3
           FROM content
           WHERE s.network_id = content.network_id AND s.id = content.id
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
           UPDATE knowledge.secrets
           SET state = $3, ciphertext = NULL, iv = NULL, token_hash = NULL, closed_at = $4
           WHERE network_id = $1 AND id = $2 AND state = 'pending' AND #{past}
           """,
           [Sql.network(tx), id, Atom.to_string(state), now]
         ) do
      1 -> :ok
      0 -> :gone
    end
  end

  @impl true
  def add_pin(tx, pin) do
    Sql.run(
      "UPDATE knowledge.secret_pins SET used_at = $3 WHERE network_id = $1 AND secret_id = $2 AND used_at IS NULL",
      [Sql.network(tx), pin.secret_id, pin.inserted_at]
    )

    Sql.run(
      """
      INSERT INTO knowledge.secret_pins
        (network_id, id, secret_id, email, ip_hash, salt, pin_hash, expires_at, inserted_at)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
      """,
      [
        Sql.network(tx),
        pin.id,
        pin.secret_id,
        pin.email,
        pin.ip_hash,
        pin.salt,
        pin.pin_hash,
        pin.expires_at,
        pin.inserted_at
      ]
    )

    :ok
  end

  @impl true
  def count_pins(reader, by, value, since) do
    column = Map.fetch!(%{secret: "secret_id", email: "email", ip: "ip_hash"}, by)

    [[n]] =
      Sql.rows(
        "SELECT count(*) FROM knowledge.secret_pins WHERE network_id = $1 AND #{column} = $2 AND inserted_at >= $3",
        [Sql.network(reader), value, since]
      )

    n
  end

  @impl true
  def claim_attempt(tx, secret_id, now, max) do
    case Sql.rows(
           """
           UPDATE knowledge.secret_pins SET attempts = attempts + 1
           WHERE network_id = $1 AND secret_id = $2 AND used_at IS NULL AND expires_at > $3 AND attempts < $4
           RETURNING id, salt, pin_hash
           """,
           [Sql.network(tx), secret_id, now, max]
         ) do
      [[id, salt, hash]] -> {:ok, %{id: id, salt: salt, pin_hash: hash}}
      [] -> :error
    end
  end

  @impl true
  def use_pin(tx, id, now) do
    Sql.run("UPDATE knowledge.secret_pins SET used_at = $3 WHERE network_id = $1 AND id = $2", [
      Sql.network(tx),
      id,
      now
    ])

    :ok
  end

  @impl true
  def purge_pins(tx, before) do
    Sql.run(
      """
      DELETE FROM knowledge.secret_pins p
      WHERE p.network_id = $1 AND p.inserted_at < $2
        AND NOT EXISTS (
          SELECT 1 FROM knowledge.secrets s
          WHERE s.network_id = $1 AND s.id = p.secret_id AND s.state = 'pending')
        AND NOT EXISTS (
          SELECT 1 FROM knowledge.secret_requests r
          WHERE r.network_id = $1 AND r.id = p.secret_id AND r.state = 'waiting')
      """,
      [Sql.network(tx), before]
    )

    :ok
  end

  @impl true
  def log(tx, e) do
    Sql.run(
      """
      INSERT INTO knowledge.secret_audit
        (network_id, id, secret_id, owner, action, actor, channel, recipient_email, subject, at,
         kind, depositor_email, depositor_verified)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
      """,
      [
        Sql.network(tx),
        e.id,
        e.secret_id,
        e.owner,
        Atom.to_string(e.action),
        e.actor,
        e.channel,
        e.recipient_email,
        e.subject,
        e.at,
        Atom.to_string(e.kind),
        e.depositor_email,
        e.depositor_verified
      ]
    )

    :ok
  end

  # ids are compared as bytes, as the other adapter does, whatever the collation of the database
  @impl true
  def audit(reader, filter, %{limit: limit, before: before}) do
    {mine, params} = audit_filter(filter, 3)
    {after_line, position} = audit_after(before, 3 + length(params))

    """
    SELECT id, secret_id, owner, action, actor, channel, recipient_email, subject, at,
      kind, depositor_email, depositor_verified
    FROM knowledge.secret_audit WHERE network_id = $1 #{mine} #{after_line}
    ORDER BY at DESC, id COLLATE "C" DESC LIMIT $2
    """
    |> Sql.rows([Sql.network(reader), limit] ++ params ++ position)
    |> Enum.map(fn [id, secret_id, owner, action, actor, channel, email, subject, at | rest] ->
      [kind, depositor, verified] = rest

      %{
        id: id,
        secret_id: secret_id,
        owner: owner,
        action: action(action),
        actor: actor,
        channel: channel,
        recipient_email: email,
        subject: subject,
        at: at,
        # lines written before requests existed have no kind
        kind: if(kind == "request", do: :request, else: :send),
        depositor_email: depositor,
        depositor_verified: verified
      }
    end)
  end

  @impl true
  def audit_total(reader, filter) do
    {mine, params} = audit_filter(filter, 2)

    [[n]] =
      Sql.rows(
        "SELECT count(*) FROM knowledge.secret_audit WHERE network_id = $1 #{mine}",
        [Sql.network(reader) | params]
      )

    n
  end

  defp audit_filter(:all, _n), do: {"", []}
  defp audit_filter({:owner, owner}, n), do: {"AND owner = $#{n}", [owner]}

  defp audit_after(nil, _n), do: {"", []}

  defp audit_after({at, id}, n),
    do: {~s|AND (at, id COLLATE "C") < ($#{n}, $#{n + 1})|, [at, id]}

  @impl true
  def count_audit(reader, secret_id, action) do
    [[n]] =
      Sql.rows(
        "SELECT count(*) FROM knowledge.secret_audit WHERE network_id = $1 AND secret_id = $2 AND action = $3",
        [Sql.network(reader), secret_id, Atom.to_string(action)]
      )

    n
  end

  # every state and action named here: the node that reads a row may not have loaded any other module that
  # names it
  defp state("pending"), do: :pending
  defp state("collected"), do: :collected
  defp state("cancelled"), do: :cancelled
  defp state("expired"), do: :expired

  defp action("created"), do: :created
  defp action("requested"), do: :requested
  defp action("opened"), do: :opened
  defp action("pin_failed"), do: :pin_failed
  defp action("pasted"), do: :pasted
  defp action("collected"), do: :collected
  defp action("cancelled"), do: :cancelled
  defp action("expired"), do: :expired

  defp secret([
         id,
         owner,
         owner_user_id,
         channel,
         subject,
         email,
         token_hash,
         ciphertext,
         iv,
         state,
         created_at,
         expires_at,
         closed_at
       ]) do
    %Secret{
      id: id,
      owner: owner,
      owner_user_id: owner_user_id,
      channel: channel,
      subject: subject,
      recipient_email: email,
      token_hash: token_hash,
      ciphertext: ciphertext,
      iv: iv,
      state: state(state),
      created_at: created_at,
      expires_at: expires_at,
      closed_at: closed_at
    }
  end
end
