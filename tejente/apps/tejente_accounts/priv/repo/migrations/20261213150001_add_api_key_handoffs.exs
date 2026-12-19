defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.AddApiKeyHandoffs do
  use Ecto.Migration

  # Whether a key is offered as a destination of handoffs (AU12). Expand only: null = no.
  def change do
    alter table(:api_keys, prefix: "accounts") do
      add :available_for_handoffs, :boolean
    end
  end
end
