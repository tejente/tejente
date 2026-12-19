defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateInvitationsAndReservedActors do
  use Ecto.Migration

  # Invitations to join a network (IV1) and the actor names that left one (MB3). New tables: nothing
  # running reads them yet (expand).
  @prefix "networks"

  def change do
    create table(:invitations, prefix: @prefix, primary_key: false) do
      add :id, :text, primary_key: true
      # excellent_migrations:safety-assured-for-next-line column_reference_added
      add :network_id, references(:networks, type: :text, prefix: @prefix), null: false
      add :email, :text, null: false
      add :actor_id, :text, null: false
      add :kind, :text, null: false
      add :roles, {:array, :text}, null: false, default: []
      add :admin, :boolean, null: false, default: false
      add :token_hash, :text, null: false
      add :created_by, :text, null: false
      add :expires_at, :timestamptz, null: false
      add :status, :text, null: false, default: "pending"
      add :accepted_by, :text
      timestamps(type: :timestamptz)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:invitations, [:token_hash], prefix: @prefix)
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:invitations, [:network_id, :status], prefix: @prefix)

    # excellent_migrations:safety-assured-for-next-line check_constraint_added
    create constraint(:invitations, :invitations_status_check,
             prefix: @prefix,
             check: "status IN ('pending', 'accepted', 'revoked')"
           )

    create table(:reserved_actors, prefix: @prefix, primary_key: false) do
      # excellent_migrations:safety-assured-for-next-line column_reference_added
      add :network_id, references(:networks, type: :text, prefix: @prefix),
        primary_key: true,
        null: false

      add :actor_id, :text, primary_key: true, null: false
    end
  end
end
