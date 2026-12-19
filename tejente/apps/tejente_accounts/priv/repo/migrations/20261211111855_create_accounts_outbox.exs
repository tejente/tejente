defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.CreateAccountsOutbox do
  use Ecto.Migration

  def change, do: Tejente.EventBus.Migration.change(prefix: "accounts")
end
