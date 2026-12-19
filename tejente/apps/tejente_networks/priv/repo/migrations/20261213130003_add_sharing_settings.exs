defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddSharingSettings do
  use Ecto.Migration

  # What a network shows and sends about its members and documents (MB7, CU12). Null = off.
  def change do
    alter table(:settings, prefix: "networks") do
      add :show_member_emails, :boolean
      add :email_document_notices, :boolean
    end
  end
end
