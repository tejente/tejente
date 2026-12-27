defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateOnboardingChoices do
  use Ecto.Migration

  # OG2 (ADR-130): what each person answered to the onboarding guide, when they read it and when they said no. A
  # tenant table under row level security (ADR-031). No stored struct changes and the previous release does not
  # read it. Expand only.
  @prefix "knowledge"

  def change do
    create table(:onboarding_choices, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :actor, :text, null: false, primary_key: true
      add :read_at, :timestamptz
      add :declined_at, :timestamptz
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.onboarding_choices ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.onboarding_choices FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.onboarding_choices
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.onboarding_choices"
  end
end
