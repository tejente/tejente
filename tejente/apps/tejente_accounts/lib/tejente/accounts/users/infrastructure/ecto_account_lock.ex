defmodule Tejente.Accounts.Users.Infrastructure.EctoAccountLock do
  @moduledoc "Adapter of `AccountLock`, on the repo of this context."
  @behaviour Tejente.Accounts.Users.Domain.AccountLock

  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @impl true
  def lock(user_id), do: Tejente.EventBus.AccountLock.lock!(Repo, user_id)
end
