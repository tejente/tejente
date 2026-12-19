defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddMembershipWakeOnHandoff do
  use Ecto.Migration

  # The wake preference (MC19). Expand step 1 of 2: nullable; readers treat null as false.
  @prefix "networks"

  def change do
    alter table(:memberships, prefix: @prefix) do
      add :wake_on_handoff, :boolean
    end
  end
end
