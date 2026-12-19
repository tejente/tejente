defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeNoticeOutbox do
  use Ecto.Migration

  # Notices written with their effects and delivered later as digests (adapters-pg `outbox`,
  # ADR-009). Not the framework event outbox (`domain_events`), hence the name.
  @prefix "knowledge"

  def change do
    create table(:notice_outbox, prefix: @prefix, primary_key: false) do
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY", primary_key: true
      add :network_id, :text, null: false
      add :id, :text, null: false
      add :data, :jsonb, null: false
      add :delivered_at, :timestamptz
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:notice_outbox, [:network_id, :id], prefix: @prefix)

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:notice_outbox, [:network_id, :seq],
             prefix: @prefix,
             name: :notice_outbox_pending,
             where: "delivered_at IS NULL"
           )
  end
end
