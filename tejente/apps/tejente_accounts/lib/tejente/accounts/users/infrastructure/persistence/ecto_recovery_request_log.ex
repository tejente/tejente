defmodule Tejente.Accounts.Users.Infrastructure.Persistence.EctoRecoveryRequestLog do
  @moduledoc "Postgres adapter of `RecoveryRequestLog` (table `accounts.password_recovery_requests`)."
  @behaviour Tejente.Accounts.Users.Domain.RecoveryRequestLog

  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @impl true
  def record(email, ip_hash, now) do
    Repo.query!(
      """
      INSERT INTO accounts.password_recovery_requests (id, email, ip_hash, inserted_at)
      VALUES ($1, $2, $3, $4)
      """,
      [Ecto.UUID.bingenerate(), email, ip_hash, now]
    )

    :ok
  end

  @impl true
  def count(field, value, since) when field in [:email, :ip_hash] do
    column = Atom.to_string(field)

    %{rows: [[n]]} =
      Repo.query!(
        "SELECT count(*) FROM accounts.password_recovery_requests WHERE #{column} = $1 AND inserted_at > $2",
        [value, since]
      )

    n
  end
end
