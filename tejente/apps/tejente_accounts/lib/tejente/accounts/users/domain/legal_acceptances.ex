defmodule Tejente.Accounts.Users.Domain.LegalAcceptances do
  @moduledoc "Port: what a new account accepted of the legal texts (LT12), which their module keeps."

  @doc "Called inside the transaction that creates the account."
  @callback record(
              user_id :: String.t(),
              shown :: %{number: pos_integer() | nil, hash: String.t(), locale: String.t()},
              at :: DateTime.t()
            ) :: :ok
end
