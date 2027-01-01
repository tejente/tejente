defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddNetworkImportState do
  use Ecto.Migration

  # SPRINT-181, ADR-158: a network being imported, and an external system that came in with one and waits to be
  # confirmed. Only nullable or defaulted columns: the previous release does not read them. Expand only.
  @prefix "knowledge"

  def change do
    alter table(:network_status, prefix: @prefix) do
      add :importing_job, :text, null: true
      add :importing_epoch, :integer, null: true
      add :indexing, :text, null: true
    end

    alter table(:external_systems, prefix: @prefix) do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :waits_confirmation, :boolean, null: false, default: false
    end
  end
end
