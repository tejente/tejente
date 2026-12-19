defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeGraphAndSearch do
  use Ecto.Migration

  # Dependency graph and the two search indexes (adapters-pg 003), per network (ADR-031).
  # HNSW indexes one column: the network filter is applied while scanning (iterative scan, B3).
  @prefix "knowledge"
  @max_dimensions 2000

  def up do
    dimensions = Application.fetch_env!(:tejente_knowledge, :embedding_dimensions)

    unless is_integer(dimensions) and dimensions in 1..@max_dimensions do
      raise "embedding_dimensions must be between 1 and #{@max_dimensions}"
    end

    create table(:edges, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :from_node, :text, null: false, primary_key: true
      add :to_node, :text, null: false, primary_key: true
      add :type, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:edges, [:network_id, :to_node, :type], prefix: @prefix, name: :edges_to)

    create table(:vector_index, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text
      add :kind, :text
      add :model, :text, null: false
      add :embedding, :"vector(#{dimensions})", null: false
      add :meta, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:vector_index, ["embedding vector_cosine_ops"],
             prefix: @prefix,
             name: :vector_index_embedding,
             using: :hnsw
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:vector_index, [:network_id, :area, :kind],
             prefix: @prefix,
             name: :vector_index_area
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:vector_index, [:network_id, :model], prefix: @prefix, name: :vector_index_model)

    # Lowercase words without accents or punctuation: the same split for texts and queries.
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    CREATE FUNCTION knowledge.tejente_words(value text) RETURNS text
    LANGUAGE sql IMMUTABLE PARALLEL SAFE
    AS $$ SELECT regexp_replace(lower(public.unaccent('public.unaccent', value)), '[^[:alnum:]]+', ' ', 'g') $$
    """

    create table(:lexical_index, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :id, :text, null: false, primary_key: true
      add :seq, :bigint, generated: "ALWAYS AS IDENTITY"
      add :area, :text
      add :kind, :text
      add :text, :text, null: false

      add :tsv, :tsvector,
        generated: "ALWAYS AS (to_tsvector('simple', knowledge.tejente_words(text))) STORED"

      add :meta, :jsonb, null: false
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:lexical_index, [:tsv], prefix: @prefix, name: :lexical_index_tsv, using: :gin)

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:lexical_index, [:network_id, :area, :kind],
             prefix: @prefix,
             name: :lexical_index_area
           )
  end

  # contract: rolling back the first release of these tables; nothing reads them yet
  def down do
    drop table(:lexical_index, prefix: @prefix)
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "DROP FUNCTION knowledge.tejente_words(text)"
    drop table(:vector_index, prefix: @prefix)
    drop table(:edges, prefix: @prefix)
  end
end
