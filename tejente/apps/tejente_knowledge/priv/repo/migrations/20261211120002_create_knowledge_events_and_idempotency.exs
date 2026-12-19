defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeEventsAndIdempotency do
  use Ecto.Migration

  # Source of truth and request deduplication (adapters-pg 001), one set per network (ADR-031).
  @prefix "knowledge"

  def change do
    create table(:events, prefix: @prefix, primary_key: false) do
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY", primary_key: true
      add :network_id, :text, null: false
      add :id, :text, null: false
      add :type, :text, null: false
      add :at, :timestamptz, null: false
      add :actor, :text, null: false
      add :area, :text
      add :stream, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:events, [:network_id, :id], prefix: @prefix)
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:events, [:network_id, :stream, :seq], prefix: @prefix, name: :events_stream)
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:events, [:network_id, :area, :seq], prefix: @prefix, name: :events_area)

    create table(:idempotency, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :key, :text, null: false, primary_key: true
      add :result, :jsonb, null: false
      add :created_at, :timestamptz, null: false, default: fragment("now()")
    end
  end
end
