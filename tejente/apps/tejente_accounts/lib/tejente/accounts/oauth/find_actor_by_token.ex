defmodule Tejente.Accounts.OAuth.FindActorByToken do
  @moduledoc """
  OA5, OA8: an OAuth access token that the server already checked (valid, not expired, for this network)
  becomes an **agent actor**, the same kind `FindActorByApiKey` makes: the owner, the network, the
  permissions, capped by the owner's **current** roles. `input`: `user_id`, `network`, `client_id`,
  `client_name` and `permissions` (what the scopes mean, expanded by the web). With `full: true` (the `full`
  scope, AK1) the list is ignored and the actor gets what the owner holds now (`Roles.full_permissions/1`),
  at every call.

  The token is only as alive as its connection: when the person revoked that agent there is no live
  connection and the token is refused even if it has not expired. The actor's id is the connection's, so
  what the agent does is attributed to it, as to a key.

  With `touch: false` the connection is not marked as used: the check of a webhook delivery (MC36).
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Roles

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()

    with {:ok, user_id} <- UserId.new(input[:user_id]),
         %{} = connection <-
           deps.repository.active_connection(input[:user_id], input[:network], input[:client_id]),
         %{} = owner <- deps.users.search(user_id) do
      if input[:touch] != false, do: touch(deps, connection, now)

      actor =
        Tejente.Shared.Actor.agent(
          connection.id,
          input[:user_id],
          permissions(input, owner),
          input[:network]
        )

      {:ok, %{actor | label: connection.client_name <> " (OAuth)"}}
    else
      _ -> {:error, :invalid_token}
    end
  end

  defp permissions(%{full: true}, owner), do: Roles.full_permissions(owner.roles)
  defp permissions(input, owner), do: cap(input[:permissions] || [], owner)

  defp cap(permissions, owner) do
    case Roles.effective_permissions(owner.roles) do
      :all -> permissions
      held -> Enum.filter(permissions, &(&1 in held))
    end
  end

  defp touch(deps, connection, now), do: deps.repository.touch_connection(connection.id, now)

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end
