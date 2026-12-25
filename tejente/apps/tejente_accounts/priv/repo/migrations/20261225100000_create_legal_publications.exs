defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateLegalPublications do
  use Ecto.Migration

  # LT2: every publication of the legal texts of the instance. Rows are only added; the number is the key, so two
  # publications from the same one cannot both be written. New table, nothing existing reads it: the rollback is
  # dropping it.
  def change do
    create table(:legal_publications, prefix: "accounts", primary_key: false) do
      add :number, :integer, primary_key: true
      add :operator_name, :string, null: false
      add :operator_contact, :string, null: false
      add :terms_en, :text, null: false
      add :terms_es, :text
      add :privacy_en, :text, null: false
      add :privacy_es, :text
      # no foreign key: a publication outlives the account that made it
      add :published_by, :uuid, null: false
      add :published_at, :utc_datetime_usec, null: false
    end
  end
end
