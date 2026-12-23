defmodule Tejente.Networks.Memberships.Domain.AccountLock do
  @moduledoc """
  Port: the lock of an account, inside the transaction of this context and held until it commits. Take it
  before asking the other context about that account (`Tejente.EventBus.AccountLock`). The onboarding of the
  instance takes it with a key of its own to serialize its two writes (ON11, ON16).
  """
  @callback lock(user_id :: String.t()) :: :ok
end
