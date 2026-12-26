defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateRegistration do
  use Ecto.Migration

  # Whether the instance takes strangers in, and the limits of their networks (OR1): one row, none until it is
  # saved. Expand only: the previous version does not read it, so for it registration is closed.
  def change do
    create table(:registration, primary_key: false, prefix: "networks") do
      add :id, :string, primary_key: true
      add :open, :boolean, null: false
      add :max_networks, :integer, null: false
      add :invitations_per_day, :integer, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end
  end
end
