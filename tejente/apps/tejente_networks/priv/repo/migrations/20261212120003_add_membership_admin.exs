defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddMembershipAdmin do
  use Ecto.Migration

  # Network admin (MB1). Expand step 1 of 2: nullable; readers treat null as false.
  @prefix "networks"

  def change do
    alter table(:memberships, prefix: @prefix) do
      add :admin, :boolean
    end
  end
end
