defmodule Tejente.Accounts.Users.Application.RequestEmailCode do
  @moduledoc """
  ON38: a six-digit code for an e-mail that has no account yet, to prove that whoever is about to create the
  account reads it. `input`: `email` and `ip` (only used to limit).

  Returns `{:ok, %{request_id, delivery: %{to, code, expires_at}}}`: the web sends the mail from `delivery`
  and never puts the code anywhere else. Unlike the sign-in code (`RequestLoginCode`), whoever asks is the
  instance account on its onboarding, so it is told why there is none: `{:error, :invalid_email}`,
  `{:error, :email_taken}` or `{:error, :too_many_requests}` (3 per e-mail and 10 per IP and hour, counting
  the codes made). No event is published.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.SixDigitCode
  alias Tejente.Accounts.Users.Application.{LoginPolicy, RequestLimit}
  alias Tejente.Accounts.Users.Domain.Email

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()
    ip_hash = RequestLimit.ip_hash("email-code", input[:ip])

    with {:ok, key, email} <- email(input[:email]),
         nil <- deps.repository.search_by_email(email),
         true <- RequestLimit.allowed?(deps.email_codes, key, ip_hash, now) do
      issue(deps, key, ip_hash, now)
    else
      false -> {:error, :too_many_requests}
      {:error, :invalid_email} = error -> error
      _account -> {:error, :email_taken}
    end
  end

  defp email(value) do
    with key when is_binary(key) <- LoginPolicy.key(value),
         {:ok, email} <- Email.new(key) do
      {:ok, key, email}
    else
      _ -> {:error, :invalid_email}
    end
  end

  defp issue(deps, key, ip_hash, now) do
    {code, salt, hash} = SixDigitCode.generate()
    id = deps.email_codes.next_id()
    expires_at = DateTime.add(now, SixDigitCode.ttl_seconds(), :second)

    :ok =
      deps.email_codes.insert(%{
        id: id,
        email: key,
        salt: salt,
        code_hash: hash,
        ip_hash: ip_hash,
        expires_at: expires_at,
        inserted_at: now
      })

    {:ok, %{request_id: id, delivery: %{to: key, code: code, expires_at: expires_at}}}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
