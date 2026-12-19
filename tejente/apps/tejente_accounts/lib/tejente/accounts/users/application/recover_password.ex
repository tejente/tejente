defmodule Tejente.Accounts.Users.Application.RecoverPassword do
  @moduledoc """
  PWR4, PWR5: the page of the link. A person who forgot their password chooses a new one (12 to 72 bytes,
  and not the temporary one still in force). The token is spent (once, atomically), the old password stops
  working, every session of the person closes (their agents keep working) and they enter with a normal
  session. `input`: `token`, `new_password`, `user_agent`. Returns the token of the new session.

  An expired, used, replaced or invented token is the same `{:error, :invalid_token}`. A password that is
  not valid leaves the link usable. The count of wrong passwords of AUTH18 is not touched (PWR6).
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
           deps.session_tokens.user_id(hash, Sessions.recovery(), Sessions.recovery_since(now)),
         %User{} = user <- deps.repository.search(UserId.new!(id)),
         {:ok, new} <- Password.new(input[:new_password]),
         :ok <- different(deps, new, user, now) do
      hashed = deps.password_hasher.hash(Password.value(new))
      deps.transaction.run(fn -> replace(deps, user, hash, hashed, now, input[:user_agent]) end)
    else
      {:error, {:invalid, _, _}} = error -> error
      {:error, :same_password} = error -> error
      _ -> {:error, :invalid_token}
    end
  end

  # AUTH12: a temporary password in force cannot be chosen again as the new one.
  defp different(deps, new, user, now) do
    if User.temporary_active?(user, now) and
         deps.password_hasher.verify(Password.value(new), user.hashed_password),
       do: {:error, :same_password},
       else: :ok
  end

  defp replace(deps, user, hash, hashed, now, user_agent) do
    user_id = UserId.value(user.id)
    {changed, events} = User.recover_password(user, hashed, now)
    {token, session} = SessionToken.build(user.id, Sessions.session(), now, user_agent)

    # spending the token is the first write: of two concurrent uses only one finds it to delete
    with :ok <- spend(deps, user_id, hash),
         :ok <- Tejente.Shared.UseCase.save_and_publish(deps, changed, events),
         :ok <- deps.session_tokens.delete_all(user_id, nil),
         :ok <- deps.session_tokens.insert(session),
         :ok <- deps.repository.record_login(user.id, now) do
      {:ok, token}
    end
  end

  defp spend(deps, user_id, hash) do
    case deps.session_tokens.delete_for_user(user_id, hash) do
      :ok -> :ok
      {:error, :not_found} -> {:error, :invalid_token}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
