defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.AddUserAgentToSessionTokens do
  use Ecto.Migration

  # AUTH16: the browser of a session, as it announced itself (trimmed), so the person can tell their
  # sessions apart. No address is kept. Nullable: older sessions have none.
  def change do
    alter table(:session_tokens, prefix: "accounts") do
      add :user_agent, :string, size: 255
    end
  end
end
