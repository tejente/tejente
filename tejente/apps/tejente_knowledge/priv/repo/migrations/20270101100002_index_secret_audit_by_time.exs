defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.IndexSecretAuditByTime do
  use Ecto.Migration

  # The audit of one-time secrets is read in pages ordered by time and id (ADR-103). Indexes of a table that is
  # new in this release: expand.
  @prefix "knowledge"

  def change do
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(
      index(:secret_audit, [:network_id, :at, ~s|id COLLATE "C"|],
        prefix: @prefix,
        name: :secret_audit_by_time
      )
    )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(
      index(:secret_audit, [:network_id, :owner, :at],
        prefix: @prefix,
        name: :secret_audit_by_owner_and_time
      )
    )
  end
end
