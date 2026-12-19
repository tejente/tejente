defmodule Tejente.Accounts.Users.Application.ChangeTemporaryPassword do
  @moduledoc """
  AUTH12: the page of the forced change. Whoever signed in with a temporary password holds a restricted
  session (context `password_change`, one hour) that no other lookup accepts. Here they choose a password
  of their own (12 to 72 bytes, not the temporary one): the temporary one stops working, every session of
  the account closes, the restricted token is spent and they enter with a normal session. `input`: `token`,
  `new_password`. Returns the token of the normal session.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Sessions
  alias Tejente.Accounts.Users.Domain.{Password, SessionToken, User}

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()

    with {:ok, hash} <- SessionToken.hash(input[:token]),
         id when is_binary(id) <-
           deps.session_tokens.user_id(hash, Sessions.change(), Sessions.change_since(now)),
         %User{must_change_password: true} = user <- deps.repository.search(UserId.new!(id)),
         {:ok, new} <- Password.new(input[:new_password]),
         :ok <- different(deps, new, user) do
      hashed = deps.password_hasher.hash(Password.value(new))
      deps.transaction.run(fn -> replace(deps, user, hashed, now, input[:user_agent]) end)
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_token}
    end
  end

  defp different(deps, new, user) do
    if deps.password_hasher.verify(Password.value(new), user.hashed_password),
      do: {:error, :same_password},
      else: :ok
  end

  defp replace(deps, user, hashed, now, user_agent) do
    {changed, events} = User.change_password(user, hashed, true, now)
    {token, session} = SessionToken.build(user.id, Sessions.session(), now, user_agent)

    with :ok <- Tejente.Shared.UseCase.save_and_publish(deps, changed, events),
         :ok <- deps.session_tokens.delete_all(UserId.value(user.id), nil),
         :ok <- deps.session_tokens.insert(session),
         :ok <- deps.repository.record_login(user.id, now) do
      {:ok, token}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
