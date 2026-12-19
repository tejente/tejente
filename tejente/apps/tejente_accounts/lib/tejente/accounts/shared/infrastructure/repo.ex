defmodule Tejente.Accounts.Shared.Infrastructure.Repo do
  use Ecto.Repo, otp_app: :tejente_accounts, adapter: Ecto.Adapters.Postgres

  # PgBouncer in `transaction` mode: no named prepared statement may outlive its query. Ecto reads
  # `prepare` per operation; its inserts, updates and deletes name theirs through `cache_statement`.
  @impl true
  def default_options(_operation), do: [prepare: :unnamed, cache_statement: false]
end
