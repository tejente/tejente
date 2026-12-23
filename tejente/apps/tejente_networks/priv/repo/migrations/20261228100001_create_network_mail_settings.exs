defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateNetworkMailSettings do
  use Ecto.Migration

  # The mail a network sends with instead of the one of the instance (ML5): at most one row per network.
  # `secret` is encrypted by the application. Expand only: the previous version does not read the table.
  def change do
    create table(:mail_settings, primary_key: false, prefix: "networks") do
      add :network_id, :string, primary_key: true
      add :provider, :string, null: false
      add :sender, :string, null: false
      add :host, :string
      add :port, :integer
      add :encryption, :string
      add :username, :string
      add :secret, :binary
      add :failed_at, :utc_datetime_usec
      add :failure, :string
      add :updated_at, :utc_datetime_usec, null: false
    end
  end
end
