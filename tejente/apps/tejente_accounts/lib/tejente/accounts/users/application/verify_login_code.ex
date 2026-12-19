defmodule Tejente.Accounts.Users.Application.VerifyLoginCode do
  @moduledoc """
  CL4-CL7: the person types the six-digit code they were sent. `input`: `email`, `request_id`, `code` and
  `user_agent` (to tell their sessions apart, AUTH16).

  Returns `{:ok, token}` (a normal session), `{:password_change_required, token}` (an account whose password is
  still a temporary one gets the restricted session of AUTH12: it must choose one of its own, and the temporary
  one stops working) or `{:error, :invalid_code}`. Every failure is the same `:invalid_code`: a wrong code, an
  expired one, a used one, one that ran out of attempts, an unknown request, a request of another address.

  Each try takes one of the 5 attempts atomically **before** the code is looked at, so concurrent guesses cannot
  get more than 5, and the code works once: spending it is atomic too, so of two simultaneous right uses only
  one opens a session. The door shares the limit of AUTH18 (`LoginPolicy`): after 8 failures for the e-mail it
  answers `{:error, {:too_many_attempts, seconds}}` without looking at the code, a wrong code counts like a wrong
  password and a success clears the count. The code is never in the event.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.{SixDigitCode, UserId}
  alias Tejente.Accounts.Users.Application.{LoginPolicy, Sessions}
  alias Tejente.Accounts.Users.Domain.{SessionToken, User}

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()
    key = LoginPolicy.key(input[:email])

    with :ok <- LoginPolicy.allow(deps, key, now) do
      input |> attempt(key, deps, now) |> LoginPolicy.settle(deps, key, now)
    end
  end

  defp attempt(input, key, deps, now) do
    with {:ok, id} <- uuid(input[:request_id]),
         {:ok, row} <- deps.login_codes.claim_attempt(id, now, SixDigitCode.max_attempts()),
         true <- row.email == key,
         true <- SixDigitCode.valid?(input[:code], row.salt, row.code_hash),
         %User{} = user <- deps.repository.search(UserId.new!(row.user_id)) do
      open(deps, user, id, now, input[:user_agent])
    else
      _ -> {:error, :invalid_code}
    end
  end

  defp open(deps, user, id, now, user_agent) do
    case deps.transaction.run(fn -> enter(deps, user, id, now, user_agent) end) do
      {:ok, {kind, token}} -> {kind, token}
      {:error, _} = error -> error
    end
  end

  # the code is spent first: of two simultaneous uses only one finds it unused, the other rolls back
  defp enter(deps, user, id, now, user_agent) do
    {user, events} = User.sign_in_by_code(user)

    # a password that is still the temporary one opens only the page that replaces it (AUTH12)
    {kind, context} =
      if user.must_change_password,
        do: {:password_change_required, Sessions.change()},
        else: {:ok, Sessions.session()}

    {token, session} = SessionToken.build(user.id, context, now, user_agent)

    with :ok <- spend(deps, id, now),
         :ok <- deps.session_tokens.insert(session),
         :ok <- record_login(deps, user, context, now),
         :ok <- deps.event_bus.publish(events) do
      {:ok, {kind, token}}
    end
  end

  # AH4: the restricted session of a forced change is not an access yet
  defp record_login(deps, user, context, now),
    do:
      if(context == Sessions.session(), do: deps.repository.record_login(user.id, now), else: :ok)

  defp spend(deps, id, now) do
    case deps.login_codes.mark_used(id, now) do
      :ok -> :ok
      :error -> {:error, :invalid_code}
    end
  end

  defp uuid(value) when is_binary(value), do: Tejente.Shared.Uuid.validate(String.trim(value))
  defp uuid(_value), do: :error

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
