defmodule Tejente.Accounts.OAuth.RegistrationLimit do
  @moduledoc """
  Dynamic registration is open to whoever reaches the endpoint (request 12): while a network is in the
  pilot, at most 100 clients may register per hour (`registrations_per_hour` in the config of
  `Tejente.Accounts.OAuth`), instance wide, so it cannot be used to fill the table.
  """
  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @per_hour 100

  @spec allow?() :: boolean()
  def allow? do
    since = NaiveDateTime.add(NaiveDateTime.utc_now(), -3600)

    %{rows: [[n]]} =
      Repo.query!("SELECT count(*) FROM oauth_clients WHERE inserted_at >= $1", [since])

    n < limit()
  end

  @doc "How many clients may register per hour."
  def limit,
    do:
      Application.get_env(:tejente_accounts, Tejente.Accounts.OAuth, [])[:registrations_per_hour] ||
        @per_hour

  @doc "How many registered in the last hour."
  def recent do
    since = NaiveDateTime.add(NaiveDateTime.utc_now(), -3600)

    %{rows: [[n]]} =
      Repo.query!("SELECT count(*) FROM oauth_clients WHERE inserted_at >= $1", [since])

    n
  end
end
