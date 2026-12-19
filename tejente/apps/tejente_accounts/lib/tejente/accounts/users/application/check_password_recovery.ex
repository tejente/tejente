defmodule Tejente.Accounts.Users.Application.CheckPasswordRecovery do
  @moduledoc """
  PWR4: whether a recovery link can still be used, for the page the link opens. `input`: `token`. An
  expired, used, replaced, invented or malformed token is the same `{:error, :invalid_token}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Users.Application.Sessions
  alias Tejente.Accounts.Users.Domain.SessionToken

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, hash} <- SessionToken.hash(input[:token]),
         id when is_binary(id) <-
           deps.session_tokens.user_id(
             hash,
             Sessions.recovery(),
             Sessions.recovery_since(deps.clock.utc_now())
           ) do
      :ok
    else
      _ -> {:error, :invalid_token}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
