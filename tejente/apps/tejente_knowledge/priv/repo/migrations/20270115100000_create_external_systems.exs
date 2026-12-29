defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateExternalSystems do
  use Ecto.Migration

  # External systems of a network (SPRINT-148, ADR-141): the systems, the PINs that confirm their values and
  # their history. Three tenant tables under row level security (ADR-031). The address and the signing secret
  # are kept encrypted. New tables only: expand. Rolling back drops them with what they hold.
  @prefix "knowledge"

  def change do
    create table(:external_systems, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false)
      add(:name, :text, null: false)
      add(:disabled, :boolean, null: false, default: false)
      add(:confirmed_sealed, :binary, null: true)
      add(:confirmed_areas, {:array, :text}, null: true)
      add(:draft_sealed, :binary, null: true)
      add(:draft_areas, {:array, :text}, null: true)
      add(:draft_pin_at, :timestamptz, null: true)
      add(:last_test_result, :text, null: true)
      add(:last_test_status, :integer, null: true)
      add(:last_test_at, :timestamptz, null: true)
      add(:tests, {:array, :timestamptz}, null: false, default: [])
      add(:created_by, :text, null: false)
      add(:created_at, :timestamptz, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(
      "CREATE UNIQUE INDEX external_systems_name_index ON knowledge.external_systems (network_id, lower(name))",
      "DROP INDEX knowledge.external_systems_name_index"
    )

    create table(:external_system_pins, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:system_id, :text, null: false)
      add(:requester, :text, null: false)
      add(:email, :text, null: false)
      add(:ip_hash, :text, null: true)
      add(:salt, :binary, null: false)
      add(:pin_hash, :binary, null: false)
      add(:attempts, :integer, null: false, default: 0)
      add(:expires_at, :timestamptz, null: false)
      add(:inserted_at, :timestamptz, null: false)
      add(:used_at, :timestamptz, null: true)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:external_system_pins, [:network_id, :system_id], prefix: @prefix))
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:external_system_pins, [:network_id, :inserted_at], prefix: @prefix))

    create table(:external_system_history, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:id, :text, null: false, primary_key: true)
      add(:seq, :bigserial, null: false)
      add(:system_id, :text, null: false)
      add(:action, :text, null: false)
      add(:actor, :text, null: false)
      add(:at, :timestamptz, null: false)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:external_system_history, [:network_id, :system_id, :seq], prefix: @prefix))

    for table <- ~w(external_systems external_system_pins external_system_history) do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute("ALTER TABLE knowledge.#{table} ENABLE ROW LEVEL SECURITY", "")
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute("ALTER TABLE knowledge.#{table} FORCE ROW LEVEL SECURITY", "")

      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute(
        """
        CREATE POLICY tenant ON knowledge.#{table}
          USING (network_id = current_setting('app.network_id', true))
          WITH CHECK (network_id = current_setting('app.network_id', true))
        """,
        "DROP POLICY tenant ON knowledge.#{table}"
      )
    end
  end
end
