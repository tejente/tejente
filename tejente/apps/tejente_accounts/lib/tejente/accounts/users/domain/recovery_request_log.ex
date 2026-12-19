defmodule Tejente.Accounts.Users.Domain.RecoveryRequestLog do
  @moduledoc """
  Port: what remembers who asked for a recovery link, so that asking can be limited (PWR3). Every request
  is recorded, whether or not the e-mail has an account, so the counts cannot tell who has one. It only
  stores; the limits are the policy of `RequestPasswordRecovery`.
  """

  @doc "Records a request: the normalised `email` and the hash of the address it came from (or nil)."
  @callback record(email :: String.t(), ip_hash :: String.t() | nil, now :: DateTime.t()) :: :ok

  @doc "How many requests of this `email` or `ip_hash` were recorded after `since`."
  @callback count(
              field :: :email | :ip_hash,
              value :: String.t(),
              since :: DateTime.t()
            ) :: non_neg_integer()
end
