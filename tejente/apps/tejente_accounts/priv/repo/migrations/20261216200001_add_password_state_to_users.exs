defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.AddPasswordStateToUsers do
  use Ecto.Migration

  # AUTH12/AUTH14. Expand step 1 of 2: a user may carry a temporary password that must be replaced
  # before anything else. Nullable; readers treat a null `must_change_password` as false.
  @prefix "accounts"

  def change do
    alter table(:users, prefix: @prefix) do
      add :must_change_password, :boolean
      add :temporary_until, :utc_datetime_usec
      add :password_changed_at, :utc_datetime_usec
    end
  end
end
