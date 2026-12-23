defmodule Tejente.Accounts.Users.Domain.NetworkMemberships do
  @moduledoc """
  Port: is this account a member of a network that is not deleted (suspended ones count)? A member is never
  given a platform role (ADR-032, amendment). Memberships belong to `networks`, so the adapter is in the
  composition root.
  """
  @callback member?(user_id :: String.t()) :: boolean()
end
