defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddDocumentToAiUsageLog do
  use Ecto.Migration

  # Which import a model call belongs to (AI7): the cost of a document, a version or an area is the
  # sum of its calls. Expand only: the columns are nullable and the rows already written stay
  # without a document.
  @prefix "knowledge"

  def change do
    alter table(:ai_usage_log, prefix: @prefix) do
      add :document_id, :text
      add :document_version, :integer
      add :job_id, :text
      add :area, :text
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:ai_usage_log, [:network_id, :document_id],
             prefix: @prefix,
             name: :ai_usage_log_network_document,
             where: "document_id IS NOT NULL"
           )

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create index(:ai_usage_log, [:network_id, :job_id],
             prefix: @prefix,
             name: :ai_usage_log_network_job,
             where: "job_id IS NOT NULL"
           )
  end
end
