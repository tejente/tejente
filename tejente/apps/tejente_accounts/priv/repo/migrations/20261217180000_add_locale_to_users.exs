defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.AddLocaleToUsers do
  use Ecto.Migration

  # I18N1. Expand: the language a person chose (or null: not chosen yet, the browser decides). Nullable and
  # read only by the web edge. Reversible: rolling back drops the column.
  @prefix "accounts"

  def change do
    alter table(:users, prefix: @prefix) do
      add :locale, :string
    end
  end
end
