defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateNetworkImports do
  use Ecto.Migration

  # SPRINT-181, ADR-158. The imports of whole networks (of the instance, not of one network), the members of an
  # imported network who wait to be invited, and the reservation of the id of one being imported: a row of
  # `networks` that says `deleted`, which the previous release takes for a tombstone, with the id of the import.
  # New tables and a nullable column: expand only. What a member or an invitation says is `text`, as where they
  # are written.
  def change do
    alter table(:networks, prefix: "networks") do
      add :importing_job, :string, null: true
    end

    create table(:network_imports, primary_key: false, prefix: "networks") do
      add :id, :string, primary_key: true
      add :request_id, :string, null: false
      add :requested_by, :string, null: false
      add :state, :string, null: false
      add :size, :bigint, null: false
      add :email, :text, null: true
      add :requested_network_id, :string, null: true
      add :network_id, :string, null: true
      add :administrator, :text, null: true
      add :holder, :string, null: true
      add :lease_until, :utc_datetime_usec, null: true
      add :epoch, :integer, null: false, default: 0
      add :failure, :string, null: true
      add :detail, :text, null: true
      add :progress, :string, null: true
      add :upload_removed, :boolean, null: false, default: false
      timestamps(type: :utc_datetime_usec)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:network_imports, [:request_id], prefix: "networks")

    create table(:awaiting_members, primary_key: false, prefix: "networks") do
      add :network_id, :string, primary_key: true
      add :actor_id, :text, primary_key: true
      add :name, :string, null: true
      add :kind, :string, null: false
      add :roles, {:array, :text}, null: false, default: []
      add :role_until, :map, null: false, default: %{}
      add :role_reason, :map, null: false, default: %{}
      add :admin, :boolean, null: false, default: false
      add :email, :text, null: true
    end
  end
end
