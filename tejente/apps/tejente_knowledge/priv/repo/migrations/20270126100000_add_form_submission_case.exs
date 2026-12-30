defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddFormSubmissionCase do
  use Ecto.Migration

  # The case a submission opened and the code of its name (SPRINT-167, ADR-152). Two nullable columns of a
  # table of this same release: expand only; rolling back drops them.
  @prefix "knowledge"

  def change do
    alter table(:form_submissions, prefix: @prefix) do
      add :case_id, :text, null: true
      add :case_code, :text, null: true
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:form_submissions, [:network_id, :case_id],
             prefix: @prefix,
             where: "case_id IS NOT NULL",
             name: :form_submissions_by_case
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:form_submissions, [:network_id, :form_id, :case_code],
             prefix: @prefix,
             where: "case_code IS NOT NULL",
             name: :form_submissions_case_code
           )
  end
end
