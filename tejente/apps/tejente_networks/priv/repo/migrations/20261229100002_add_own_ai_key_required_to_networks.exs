defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddOwnAiKeyRequiredToNetworks do
  use Ecto.Migration

  # Whether the instance demands that the network pays its AI with a key of its own (AIK6). Expand only: the default
  # covers the networks that exist and those the previous version creates.
  def change do
    alter table(:networks, prefix: "networks") do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :own_ai_key_required, :boolean, null: false, default: false
    end
  end
end
