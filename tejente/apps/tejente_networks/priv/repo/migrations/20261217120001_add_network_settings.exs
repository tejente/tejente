defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddNetworkSettings do
  use Ecto.Migration

  # What the admin fixes for the whole network (NS1, NS2). Null = never set, so nothing old reads them and
  # the behaviour of a network nobody touched does not change. `change` rolls back by dropping the columns.
  def change do
    alter table(:settings, prefix: "networks") do
      add :description, :text
      add :default_ttl, :string
      add :default_level, :string
      add :escalation_deadline, :string
      add :expiry_warning, :string
    end
  end
end
