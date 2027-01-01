defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddNetworkImportProtection do
  use Ecto.Migration

  # SPRINT-183, ADR-160: what an import of a protected file keeps: how many passwords were tried and, until the
  # job is over, the key that opens the file, sealed with the key of the instance. One nullable column: expand
  # only.
  def change do
    alter table(:network_imports, prefix: "networks") do
      add :protection, :map, null: true
    end
  end
end
