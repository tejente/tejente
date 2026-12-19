defmodule Tejente.Knowledge.Shared.Infrastructure.Repo do
  use Ecto.Repo, otp_app: :tejente_knowledge, adapter: Ecto.Adapters.Postgres

  alias Tejente.Knowledge.Shared.Infrastructure.TenantGuard

  # PgBouncer in `transaction` mode: no named prepared statement may outlive its query. Ecto reads
  # `prepare` per operation; its inserts, updates and deletes name theirs through `cache_statement`.
  @impl true
  def default_options(_operation), do: [prepare: :unnamed, cache_statement: false]

  # ADR-031, second barrier: a tenant query must filter by network_id. Instance queries opt out
  # with `skip_network_guard: true`.
  @impl true
  def prepare_query(_operation, query, opts) do
    unless opts[:skip_network_guard], do: TenantGuard.check_query!(query)
    {query, opts}
  end
end
