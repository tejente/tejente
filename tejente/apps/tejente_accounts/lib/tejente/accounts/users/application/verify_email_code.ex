defmodule Tejente.Accounts.Users.Application.VerifyEmailCode do
  @moduledoc """
  ON38: confirms an e-mail with the code it was sent. `input`: `email`, `request_id` and `code`. `:ok` spends
  the code; `{:error, :invalid_code}` is the same for a wrong code, an expired one, a used one, one that ran
  out of attempts, an unknown request and a code of another e-mail. Each try takes one of the 5 attempts
  atomically **before** the code is looked at, and spending it is atomic, so of two simultaneous right uses
  only one is accepted. It opens no session.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.SixDigitCode
  alias Tejente.Accounts.Users.Application.LoginPolicy

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()
    key = LoginPolicy.key(input[:email])

    with {:ok, id} <- uuid(input[:request_id]),
         {:ok, row} <- deps.email_codes.claim_attempt(id, now, SixDigitCode.max_attempts()),
         true <- row.email == key,
         true <- SixDigitCode.valid?(input[:code], row.salt, row.code_hash),
         :ok <- deps.email_codes.mark_used(id, now) do
      :ok
    else
      _ -> {:error, :invalid_code}
    end
  end

  defp uuid(value) when is_binary(value), do: Tejente.Shared.Uuid.validate(String.trim(value))
  defp uuid(_value), do: :error

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
