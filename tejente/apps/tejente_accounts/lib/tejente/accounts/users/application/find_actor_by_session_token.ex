defmodule Tejente.Accounts.Users.Application.FindActorBySessionToken do
  @moduledoc """
  AUTH2: the web calls it on every request/mount. Permissions are recomputed from
  the user's current roles, so a revoked role takes effect immediately.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.{Roles, Sessions}
  alias Tejente.Accounts.Users.Domain.SessionToken

  @impl true
  def run(input, deps \\ deps()) do
    valid_since = Sessions.session_since(deps.clock.utc_now())

    with {:ok, hash} <- SessionToken.hash(input[:token]),
         user_id when is_binary(user_id) <-
           deps.session_tokens.user_id(hash, Sessions.session(), valid_since),
         %{} = user <- deps.repository.search(UserId.new!(user_id)) do
      {:ok, Tejente.Shared.Actor.user(user_id, Roles.effective_permissions(user.roles))}
    else
      _ -> {:error, :invalid_token}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
