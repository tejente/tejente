defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddStorageToRegistration do
  use Ecto.Migration

  # OR10: the MB of files of each network born from open registration. Expand only: the default serves the row that
  # exists and the previous version, which does not write it.
  def change do
    alter table(:registration, prefix: "networks") do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :storage_mb, :integer, null: false, default: 200
    end
  end
end
