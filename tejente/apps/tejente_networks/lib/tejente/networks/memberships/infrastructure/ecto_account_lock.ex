defmodule Tejente.Networks.Memberships.Infrastructure.EctoAccountLock do
  @moduledoc "Adapter of `AccountLock`, on the repo of this context."
  @behaviour Tejente.Networks.Memberships.Domain.AccountLock

  alias Tejente.Networks.Shared.Infrastructure.Repo

  @impl true
  def lock(user_id), do: Tejente.EventBus.AccountLock.lock!(Repo, user_id)
end
