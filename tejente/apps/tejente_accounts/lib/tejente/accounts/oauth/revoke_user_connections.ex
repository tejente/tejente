defmodule Tejente.Accounts.OAuth.RevokeUserConnections do
  @moduledoc """
  AUTH15: a reset may also disconnect the agents of the person. This revokes every live OAuth connection of
  the user, in every network, with its tokens, and answers how many agents (client and network) were
  disconnected. `input`: `actor` (holding one of the reset permissions) and `user_id`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Users.Application.Permissions
  alias Tejente.Shared.Authorization

  @limited Permissions.fetch!("accounts.user.reset_password")
  @any Permissions.fetch!("accounts.user.reset_password_any")

  @impl true
  def run(input, deps \\ deps()) do
    actor = input[:actor]

    if Authorization.allowed?(actor, @limited) or Authorization.allowed?(actor, @any) do
      now = deps.clock.utc_now()
      user_id = input[:user_id]
      agents = deps.repository.live_agents(user_id)

      for %{network_id: network, client_id: client} <- agents do
        deps.repository.revoke_connections(user_id, network, client, now)
        deps.tokens.revoke_all(client, user_id, network)
      end

      {:ok, length(agents)}
    else
      {:error, {:forbidden, @limited}}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end
