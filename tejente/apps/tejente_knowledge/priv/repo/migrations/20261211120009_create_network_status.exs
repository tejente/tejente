defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateNetworkStatus do
  use Ecto.Migration

  # Local projection of the status of every network, fed by the events of the networks context
  # (ADR-031, TN5). Knowledge never queries the networks schema.
  @prefix "knowledge"

  def change do
    create table(:network_status, prefix: @prefix, primary_key: false) do
      add :network_id, :text, primary_key: true
      add :status, :text, null: false
      add :updated_at, :timestamptz, null: false
    end

    # excellent_migrations:safety-assured-for-next-line check_constraint_added
    create constraint(:network_status, :network_status_check,
             prefix: @prefix,
             check: "status IN ('active', 'suspended', 'deleted')"
           )
  end
end
