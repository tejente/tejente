defmodule Tejente.EventBus.AccountLock do
  @moduledoc """
  The advisory lock of an account (ADR-032, amendment). `accounts` and `networks` take it before one asks
  the other about the same account: granting a platform role and joining a network then happen one after
  the other, and the second one sees what the first committed. It works because both contexts share one
  database. The key is defined here once, so both sides take the same one.

  It is a transaction lock (it works behind PgBouncer in transaction mode) and is held until the
  outermost transaction of `repo` ends.
  """

  # Keeps account locks apart from other advisory locks in the same database.
  @seed 7422

  @spec lock!(module(), String.t()) :: :ok
  def lock!(repo, account_id) when is_binary(account_id) do
    # outside a transaction the lock would be released at once
    true = repo.in_transaction?()

    repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, $2))", [
      String.downcase(account_id),
      @seed
    ])

    :ok
  end
end
