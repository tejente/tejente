defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddNetworkExportProtection do
  use Ecto.Migration

  # SPRINT-183, ADR-160: what an export asked with a password keeps until it is made (how the key was derived,
  # and the derived key sealed with the key of the instance). One nullable column: expand only. An export
  # with none is a plain zip, as every one made before.
  def change do
    alter table(:network_exports, prefix: "knowledge") do
      add :protection, :map, null: true
    end
  end
end
