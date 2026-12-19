defmodule Tejente.Accounts.Shared.Infrastructure.Transaction do
  @moduledoc "Unit of work of the Accounts context (aggregate rows + outbox rows)."
  use Tejente.EventBus.Transaction, repo: Tejente.Accounts.Shared.Infrastructure.Repo
end
