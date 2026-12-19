defmodule Tejente.Accounts.Users.Application.RequestPasswordRecovery do
  @moduledoc """
  PWR2, PWR3: a person who forgot their password asks for a link on the sign-in page. `input`: `email` and
  `ip` (the address the request came from, only used to limit).

  Returns `{:ok, %{delivery: delivery}}` where `delivery` is `%{to, token, expires_at}` only when a token
  was created, and `nil` otherwise: the web sends the mail from it, after this use case returned, and never
  puts the token anywhere else. The answer is the same for an e-mail without account, for one that is not
  an e-mail and for a request over the limits (3 per e-mail and 10 per IP and hour), so the page cannot be
  used to find out who has an account. Every request is recorded, with or without account, so the limits
  say nothing either. Nothing here checks a password or touches the count of AUTH18 (PWR6).
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Users.Application.{LoginPolicy, RequestLimit, Sessions}
  alias Tejente.Accounts.Users.Domain.{Email, SessionToken}

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()
    key = LoginPolicy.key(input[:email])
    ip_hash = RequestLimit.ip_hash("recovery", input[:ip])

    delivery =
      if key do
        allowed? = RequestLimit.allowed?(deps.recovery_requests, key, ip_hash, now)
        :ok = deps.recovery_requests.record(key, ip_hash, now)
        if allowed?, do: create(deps, key, now)
      end

    {:ok, %{delivery: delivery}}
  end

  defp create(deps, key, now) do
    with {:ok, email} <- Email.new(key),
         %{id: id} <- deps.repository.search_by_email(email),
         {:ok, token} <- issue(deps, id, now) do
      %{
        to: Email.value(email),
        token: token,
        expires_at: DateTime.add(now, Sessions.recovery_minutes(), :minute)
      }
    else
      _ -> nil
    end
  end

  # a newer link replaces the older ones of the person
  defp issue(deps, id, now) do
    {token, session} = SessionToken.build(id, Sessions.recovery(), now)

    deps.transaction.run(fn ->
      with :ok <- deps.session_tokens.delete_context(session.user_id, Sessions.recovery()),
           :ok <- deps.session_tokens.insert(session) do
        {:ok, token}
      end
    end)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
