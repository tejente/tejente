defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateNetworksTables do
  use Ecto.Migration

  # Networks, their settings and memberships (ADR-031, ADR-032). A deleted network stays as a
  # tombstone row (status `deleted` is final); its memberships and settings are purged.
  @prefix "networks"

  def change do
    create table(:networks, prefix: @prefix, primary_key: false) do
      add :id, :text, primary_key: true
      add :name, :text, null: false
      add :status, :text, null: false
      timestamps(type: :timestamptz)
    end

    # excellent_migrations:safety-assured-for-next-line check_constraint_added
    create constraint(:networks, :networks_status_check,
             prefix: @prefix,
             check: "status IN ('active', 'suspended', 'deleted')"
           )

    create table(:settings, prefix: @prefix, primary_key: false) do
      # excellent_migrations:safety-assured-for-next-line column_reference_added
      add :network_id, references(:networks, type: :text, prefix: @prefix), primary_key: true
      add :areas, :jsonb, null: false, default: fragment("'[]'::jsonb")
      add :llm, :jsonb, null: false, default: fragment("'{}'::jsonb")
      add :quotas, :jsonb, null: false, default: fragment("'{}'::jsonb")
      add :vault_prefix, :text
      add :encryption_key_ref, :text
    end

    create table(:memberships, prefix: @prefix, primary_key: false) do
      # excellent_migrations:safety-assured-for-next-line column_reference_added
      add :network_id, references(:networks, type: :text, prefix: @prefix),
        primary_key: true,
        null: false

      add :user_id, :text, primary_key: true, null: false
      add :actor_id, :text, null: false
      add :kind, :text, null: false
      add :roles, {:array, :text}, null: false, default: []
    end

    # excellent_migrations:safety-assured-for-next-line check_constraint_added
    create constraint(:memberships, :memberships_kind_check,
             prefix: @prefix,
             check: "kind IN ('person', 'agent')"
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:memberships, [:network_id, :actor_id], prefix: @prefix)
  end
end
