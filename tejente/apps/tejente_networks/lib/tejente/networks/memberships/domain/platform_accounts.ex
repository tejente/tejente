defmodule Tejente.Networks.Memberships.Domain.PlatformAccounts do
  @moduledoc """
  Port: does this account hold a platform role? A platform account is never a member of a network
  (ADR-032, amendment). The roles belong to `accounts`, so the adapter is in the composition root.
  """
  @callback platform?(user_id :: String.t()) :: boolean()
end
