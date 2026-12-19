defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeClaims do
  use Ecto.Migration

  # Claims and their temporal projection (adapters-pg 002, ADR-011), one set per network (ADR-031).
  # `seq` keeps the order in which rows were first written; `data` holds the whole object.
  @prefix "knowledge"

  def change do
    create table(:claims, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text, null: false
      add :state, :text, null: false
      add :valid_until, :timestamptz
      add :source_location, :text, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:claims, [:network_id, :area, :state], prefix: @prefix, name: :claims_area_state)

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:claims, [:network_id, :valid_until],
             prefix: @prefix,
             name: :claims_expiry,
             where: "valid_until IS NOT NULL"
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:claims, [:network_id, :source_location], prefix: @prefix, name: :claims_source)

    create table(:claim_states, prefix: @prefix, primary_key: false) do
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY", primary_key: true
      add :network_id, :text, null: false
      add :id, :text, null: false
      add :area, :text, null: false
      add :recorded_at, :timestamptz, null: false
      add :snapshot, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently many_columns_index
    create index(
             :claim_states,
             [:network_id, :id, "recorded_at DESC", "seq DESC"],
             prefix: @prefix,
             name: :claim_states_id
           )

    # the 5-column index serves the ordered "state of an area at a moment" read (ADR-011)
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently many_columns_index
    create index(
             :claim_states,
             [:network_id, :area, :id, "recorded_at DESC", "seq DESC"],
             prefix: @prefix,
             name: :claim_states_area
           )
  end
end
