defmodule Tejente.Accounts.Users.Application.RequestLoginCode do
  @moduledoc """
  CL2, CL3: a person who prefers not to type their password asks, on the sign-in page, for a six-digit code
  sent to their e-mail. `input`: `email` and `ip` (the address the request came from, only used to limit).

  Returns `{:ok, %{request_id: id, delivery: delivery}}` where `delivery` is `%{to, code, expires_at}` only
  when a code for a person was created, and `nil` otherwise: the web sends the mail from it, after this use
  case returned and outside the request, and never puts the code anywhere else. The answer is the same for an
  e-mail without account, for one that is not an e-mail and for a request over the limits (3 per e-mail and
  10 per IP and hour): a fresh `request_id` and no delivery.

  Every request does the same work and leaves the same row (a code is generated and hashed, and stored with
  no `user_id` when there is nobody to send it to; such a row can never be verified), so neither the counts,
  nor the answer, nor the time tell who has an account. Nothing here checks a password or touches the count of
  AUTH18.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.{SixDigitCode, UserId}
  alias Tejente.Accounts.Users.Application.{LoginPolicy, RequestLimit}
  alias Tejente.Accounts.Users.Domain.Email

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()
    key = LoginPolicy.key(input[:email])
    ip_hash = RequestLimit.ip_hash("login-code", input[:ip])

    {:ok, issue(deps, key, ip_hash, now)}
  end

  defp issue(deps, nil, _ip_hash, _now),
    do: %{request_id: deps.login_codes.next_id(), delivery: nil}

  defp issue(deps, key, ip_hash, now) do
    allowed? = RequestLimit.allowed?(deps.login_codes, key, ip_hash, now)
    user_id = if allowed?, do: user_id(deps, key)

    {code, salt, hash} = SixDigitCode.generate()
    id = deps.login_codes.next_id()
    expires_at = DateTime.add(now, SixDigitCode.ttl_seconds(), :second)

    :ok =
      deps.login_codes.insert(%{
        id: id,
        email: key,
        user_id: user_id,
        salt: salt,
        code_hash: hash,
        ip_hash: ip_hash,
        expires_at: expires_at,
        inserted_at: now
      })

    delivery = if user_id, do: %{to: key, code: code, expires_at: expires_at}
    %{request_id: id, delivery: delivery}
  end

  defp user_id(deps, key) do
    with {:ok, email} <- Email.new(key),
         %{id: id} <- deps.repository.search_by_email(email) do
      UserId.value(id)
    else
      _ -> nil
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
