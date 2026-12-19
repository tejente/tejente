defmodule Tejente.Accounts.Users.Infrastructure.Persistence.EctoLoginCodeRepository do
  @moduledoc "Postgres adapter of `LoginCodeRepository` (table `accounts.login_codes`)."
  @behaviour Tejente.Accounts.Users.Domain.LoginCodeRepository

  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @columns "id, email, user_id, salt, code_hash, attempts, expires_at"

  @impl true
  def next_id, do: Ecto.UUID.generate()

  @impl true
  def insert(code) do
    Repo.query!(
      """
      INSERT INTO accounts.login_codes
        (id, email, user_id, salt, code_hash, ip_hash, expires_at, inserted_at)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
      """,
      [
        uuid(code.id),
        code.email,
        code.user_id && uuid(code.user_id),
        code.salt,
        code.code_hash,
        code.ip_hash,
        code.expires_at,
        code.inserted_at
      ]
    )

    :ok
  end

  @impl true
  def count(field, value, since) when field in [:email, :ip_hash] do
    column = Atom.to_string(field)

    %{rows: [[n]]} =
      Repo.query!(
        "SELECT count(*) FROM accounts.login_codes WHERE #{column} = $1 AND inserted_at > $2",
        [value, since]
      )

    n
  end

  # one statement: of concurrent guesses only `max` find an attempt left
  @impl true
  def claim_attempt(id, now, max) do
    case Repo.query!(
           """
           UPDATE accounts.login_codes SET attempts = attempts + 1
           WHERE id = $1 AND user_id IS NOT NULL AND used_at IS NULL AND expires_at > $2 AND attempts < $3
           RETURNING #{@columns}
           """,
           [uuid(id), now, max]
         ) do
      %{rows: [row]} -> {:ok, code(row)}
      %{rows: []} -> :error
    end
  end

  # one statement: of two simultaneous uses only one finds the code unused
  @impl true
  def mark_used(id, now) do
    case Repo.query!(
           "UPDATE accounts.login_codes SET used_at = $2 WHERE id = $1 AND used_at IS NULL",
           [uuid(id), now]
         ) do
      %{num_rows: 1} -> :ok
      %{num_rows: 0} -> :error
    end
  end

  defp code([id, email, user_id, salt, hash, attempts, expires_at]) do
    %{
      id: Ecto.UUID.load!(id),
      email: email,
      user_id: Ecto.UUID.load!(user_id),
      salt: salt,
      code_hash: hash,
      attempts: attempts,
      expires_at: expires_at
    }
  end

  defp uuid(value), do: Ecto.UUID.dump!(value)
end
