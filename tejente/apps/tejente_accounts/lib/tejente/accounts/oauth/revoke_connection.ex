defmodule Tejente.Accounts.OAuth.RevokeConnection do
  @moduledoc """
  OA8: a person revokes one of their agents. `input`: `user_id` (who asks) and `connection_id`. Only a
  connection of that person is found; anything else is `{:error, :not_found}`.

  Revoking closes every live connection of that agent in that network and all its tokens, so it stops
  entering at once; the agent's other networks and the person's other agents are not touched. Revoking
  twice is harmless.
  """
  use Tejente.Shared.UseCase

  @impl true
  def run(input, deps \\ deps()) do
    case deps.repository.get_connection(input[:connection_id], input[:user_id]) do
      nil ->
        {:error, :not_found}

      connection ->
        now = deps.clock.utc_now()

        deps.repository.revoke_connections(
          input[:user_id],
          connection.network_id,
          connection.client_id,
          now
        )

        deps.tokens.revoke_all(connection.client_id, input[:user_id], connection.network_id)
        {:ok, %{network: connection.network_id, client_name: connection.client_name}}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end
