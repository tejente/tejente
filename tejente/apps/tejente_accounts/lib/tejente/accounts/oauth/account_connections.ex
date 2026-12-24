defmodule Tejente.Accounts.OAuth.AccountConnections do
  @moduledoc "Adapter of `AccountConnections` (OR15): what an account leaves in the OAuth door goes with it."
  @behaviour Tejente.Accounts.Users.Domain.AccountConnections

  alias Tejente.Accounts.OAuth.BorutaTokens
  alias Tejente.Accounts.Shared.Infrastructure.Repo

  @impl true
  def delete_all(user_id) do
    :ok = BorutaTokens.delete_all(user_id)
    id = Ecto.UUID.dump!(user_id)

    for table <- ~w(oauth_connections oauth_pins),
        do: Repo.query!("DELETE FROM accounts.#{table} WHERE user_id = $1", [id])

    :ok
  end
end
