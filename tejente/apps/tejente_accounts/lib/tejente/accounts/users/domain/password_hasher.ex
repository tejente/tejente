defmodule Tejente.Accounts.Users.Domain.PasswordHasher do
  @moduledoc "Port: slow, salted password hashing (the adapter lives in infrastructure)."
  @callback hash(plain :: String.t()) :: String.t()
  @callback verify(plain :: String.t(), hashed :: String.t()) :: boolean()
  @doc "Spends the same time as `verify/2` when the user does not exist (no user enumeration)."
  @callback no_user_verify() :: false
end
