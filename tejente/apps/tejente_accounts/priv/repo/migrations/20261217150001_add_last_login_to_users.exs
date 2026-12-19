defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.AddLastLoginToUsers do
  use Ecto.Migration

  # AH4. Expand: when the account last opened a normal session on the instance. Nullable (null = never
  # recorded); nothing reads it but the admin screens. Reversible: rolling back drops the column.
  @prefix "accounts"

  def change do
    alter table(:users, prefix: @prefix) do
      add :last_login_at, :utc_datetime_usec
    end
  end
end
