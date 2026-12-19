defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateAnswerVerdicts do
  use Ecto.Migration

  # GP11: the verdict of the answer judge for (question, claim version, model), so asking again does
  # not pay again. A tenant table under row level security (ADR-031), `network_id` first. Expand only:
  # a new table, no backfill; it is rolled back by dropping it in a later release.
  @prefix "knowledge"

  def change do
    create table(:answer_verdicts, prefix: @prefix, primary_key: false) do
      add :network_id, :text, null: false, primary_key: true
      add :question_hash, :text, null: false, primary_key: true
      add :claim, :text, null: false, primary_key: true
      add :version, :integer, null: false, primary_key: true
      add :model, :text, null: false, primary_key: true
      add :score, :float, null: false
      add :confidence, :float, null: false
      add :judged_at, :utc_datetime_usec, null: false
    end

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.answer_verdicts ENABLE ROW LEVEL SECURITY", ""
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute "ALTER TABLE knowledge.answer_verdicts FORCE ROW LEVEL SECURITY", ""

    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
            CREATE POLICY tenant ON knowledge.answer_verdicts
              USING (network_id = current_setting('app.network_id', true))
              WITH CHECK (network_id = current_setting('app.network_id', true))
            """,
            "DROP POLICY tenant ON knowledge.answer_verdicts"
  end
end
