defmodule Tejente.Accounts.Users.Application.LogIn do
  @moduledoc """
  AUTH2: email + password → a session token for the browser cookie. `user_agent` (optional) is kept to tell
  one's sessions apart (AUTH16). Any failure is the same `:invalid_credentials` and takes the same time.

  AUTH18: after 8 wrong passwords for one e-mail in 10 minutes it answers
  `{:error, {:too_many_attempts, seconds}}` without checking the password (see `LoginPolicy`).

  AUTH12: signing in with a temporary password that has not expired answers
  `{:password_change_required, token}` instead: the token is of a restricted session that only
  `ChangeTemporaryPassword` accepts. An expired one is a wrong password.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Users.Application.{LoginPolicy, Sessions}
  alias Tejente.Accounts.Users.Domain.{Email, Password, SessionToken, User}

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()
    key = LoginPolicy.key(input[:email])

    with :ok <- LoginPolicy.allow(deps, key, now) do
      input |> attempt(deps, now) |> LoginPolicy.settle(deps, key, now)
    end
  end

  defp attempt(input, deps, now) do
    with {:ok, user} <- authenticate(input, deps) do
      if user.must_change_password,
        do: restricted(deps, user, now, input[:user_agent]),
        else: open(deps, user, now, input[:user_agent])
    end
  end

  defp open(deps, user, now, user_agent) do
    {token, session} = SessionToken.build(user.id, Sessions.session(), now, user_agent)

    with :ok <- deps.session_tokens.insert(session),
         :ok <- deps.repository.record_login(user.id, now),
         do: {:ok, token}
  end

  # AUTH12: a temporary password opens only the page that replaces it, and only until it expires.
  defp restricted(deps, user, now, user_agent) do
    if User.temporary_active?(user, now) do
      {token, session} = SessionToken.build(user.id, Sessions.change(), now, user_agent)
      with :ok <- deps.session_tokens.insert(session), do: {:password_change_required, token}
    else
      {:error, :invalid_credentials}
    end
  end

  defp authenticate(input, deps) do
    with {:ok, email} <- Email.new(input[:email]),
         {:ok, password} <- Password.new(input[:password]),
         user when not is_nil(user) <- deps.repository.search_by_email(email),
         true <- deps.password_hasher.verify(Password.value(password), user.hashed_password) do
      {:ok, user}
    else
      nil -> deps.password_hasher.no_user_verify() || {:error, :invalid_credentials}
      _ -> {:error, :invalid_credentials}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
