defmodule Tejente.Accounts.Users.Domain.AccountConnections do
  @moduledoc "Port: the agents an account let in by OAuth (request 12), which the module of OAuth keeps."

  @doc "Removes its connections, PINs and tokens, in every network."
  @callback delete_all(user_id :: String.t()) :: :ok
end
