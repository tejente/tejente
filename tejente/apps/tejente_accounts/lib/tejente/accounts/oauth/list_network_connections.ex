defmodule Tejente.Accounts.OAuth.ListNetworkConnections do
  @moduledoc """
  AG1: the live OAuth connections of one network, whoever owns them, newest first, for the admin of that network.
  `input`: `actor` (holding `accounts.connection.manage_network`) and `network`. A row has `id`, `user_id`,
  `client_name`, `scopes`, `via`, `inserted_at` and `last_used_at`; never a token.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.OAuth.Permissions

  @permission Permissions.fetch!("accounts.connection.manage_network")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission) do
      {:ok, deps.repository.list_network_connections(input[:network])}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end
