defmodule Tejente.Accounts.Users.Domain.LoginThrottle do
  @moduledoc """
  Port: what remembers the wrong passwords of an e-mail, so that sign-in can be slowed down (AUTH18). It
  only stores; how many and for how long is the policy of `LogIn`.
  """

  @doc "Remembers a wrong password for `key` (a normalised e-mail) at `now`."
  @callback record_failure(key :: String.t(), now :: DateTime.t()) :: :ok

  @doc "The wrong passwords of `key` after `since`, oldest first."
  @callback recent_failures(key :: String.t(), since :: DateTime.t()) :: [DateTime.t()]

  @doc "Forgets every wrong password of `key` (a successful sign-in)."
  @callback clear(key :: String.t()) :: :ok
end
