defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddMembershipJoinedAt do
  use Ecto.Migration

  # When a member joined (MB2, AH3). Expand only: null = a member from before the column existed.
  def change do
    alter table(:memberships, prefix: "networks") do
      add :joined_at, :utc_datetime_usec
    end
  end
end
