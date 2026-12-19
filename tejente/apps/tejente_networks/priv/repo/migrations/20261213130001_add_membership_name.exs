defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddMembershipName do
  use Ecto.Migration

  # How a member is identified inside a network (MB5). Expand only: null = the actor id.
  def change do
    alter table(:memberships, prefix: "networks") do
      add :name, :string, size: 60
    end
  end
end
