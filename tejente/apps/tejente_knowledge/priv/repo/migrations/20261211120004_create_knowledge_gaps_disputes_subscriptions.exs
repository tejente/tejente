defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeGapsDisputesSubscriptions do
  use Ecto.Migration

  # Projections and queues (adapters-pg 002), one set per network (ADR-031).
  @prefix "knowledge"
  @max_dimensions 2000

  def change do
    dimensions = Application.fetch_env!(:tejente_knowledge, :embedding_dimensions)

    unless is_integer(dimensions) and dimensions in 1..@max_dimensions do
      raise "embedding_dimensions must be between 1 and #{@max_dimensions}"
    end

    create table(:gaps, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text
      add :state, :text, null: false
      add :proposal, :text
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:gaps, [:network_id, :area, :state], prefix: @prefix, name: :gaps_area_state)

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:gaps, [:network_id, :proposal],
             prefix: @prefix,
             name: :gaps_proposal,
             where: "proposal IS NOT NULL"
           )

    create table(:disputes, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :claim, :text, null: false
      add :against, :text
      add :open, :boolean, null: false
      add :escalates_at, :timestamptz, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:disputes, [:network_id, :claim],
             prefix: @prefix,
             name: :disputes_claim,
             where: "open"
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:disputes, [:network_id, :against],
             prefix: @prefix,
             name: :disputes_against,
             where: "open"
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:disputes, [:network_id, :escalates_at],
             prefix: @prefix,
             name: :disputes_due,
             where: "open"
           )

    create table(:subscriptions, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :recipient, :text, null: false
      add :claim, :text
      add :area, :text
      add :target_key, :text, null: false
      add :query_vector, :"vector(#{dimensions})"
      add :until, :timestamptz, null: false
      add :data, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:subscriptions, [:network_id, :claim],
             prefix: @prefix,
             name: :subscriptions_claim,
             where: "claim IS NOT NULL"
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:subscriptions, [:network_id, :area],
             prefix: @prefix,
             name: :subscriptions_area,
             where: "area IS NOT NULL"
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:subscriptions, [:network_id, :recipient, :target_key],
             prefix: @prefix,
             name: :subscriptions_same
           )
  end
end
