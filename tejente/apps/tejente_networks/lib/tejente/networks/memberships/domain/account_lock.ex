defmodule Tejente.Networks.Memberships.Domain.AccountLock do
  @moduledoc """
  Port: the lock of an account, inside the transaction of this context and held until it commits. Take it
  before asking the other context about that account (`Tejente.EventBus.AccountLock`).
  """
  @callback lock(user_id :: String.t()) :: :ok
end
