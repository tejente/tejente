defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateNetworkAiKeys do
  use Ecto.Migration

  # The OpenRouter key a network pays its AI with instead of the one of the instance (AIK1): at most one row per
  # network. `secret` is encrypted by the application. Expand only: the previous version does not read the table.
  def change do
    create table(:ai_keys, primary_key: false, prefix: "networks") do
      add :network_id, :string, primary_key: true
      add :secret, :binary, null: false
      add :last4, :string, null: false
      add :failed_at, :utc_datetime_usec
      add :failure, :string
      add :updated_at, :utc_datetime_usec, null: false
    end
  end
end
