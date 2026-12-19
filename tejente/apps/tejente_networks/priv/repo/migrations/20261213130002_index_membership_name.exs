defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.IndexMembershipName do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create unique_index(:memberships, ["network_id", "lower(name)"],
             prefix: "networks",
             name: :memberships_network_id_name_index,
             concurrently: true
           )
  end
end
