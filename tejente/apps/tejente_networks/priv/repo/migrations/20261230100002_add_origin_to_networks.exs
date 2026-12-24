defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddOriginToNetworks do
  use Ecto.Migration

  # Who a network was born from (OR3): the instance, or open registration, and then which account. Expand only: the
  # default covers the networks that exist and those the previous version creates.
  def change do
    alter table(:networks, prefix: "networks") do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :origin, :string, null: false, default: "instance"
      add :opened_by, :string
    end
  end
end
