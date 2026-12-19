defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateRoles do
  use Ecto.Migration

  # The role catalog of a network (RO1). A new table, so nothing running reads it yet (expand); the
  # roles already in use (members, open invitations, areas) are put in it by an idempotent backfill (RO4).
  @prefix "networks"

  def up do
    create table(:roles, prefix: @prefix, primary_key: false) do
      # excellent_migrations:safety-assured-for-next-line column_reference_added
      add :network_id, references(:networks, type: :text, prefix: @prefix),
        primary_key: true,
        null: false

      add :id, :text, primary_key: true, null: false
      add :name, :text, null: false
      add :description, :text
      timestamps(type: :timestamptz)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:roles, ["network_id", "lower(name)"],
             prefix: @prefix,
             name: :roles_network_id_lower_name_index
           )

    flush()
    Tejente.Networks.Roles.Infrastructure.Backfill.run(repo())
  end

  # Nothing running reads the table (expand), so reverting it only drops it; the backfill has nothing to undo.
  def down do
    # excellent_migrations:safety-assured-for-next-line table_dropped
    drop table(:roles, prefix: @prefix)
  end
end
