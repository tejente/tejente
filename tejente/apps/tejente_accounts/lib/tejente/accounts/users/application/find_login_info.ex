defmodule Tejente.Accounts.Users.Application.FindLoginInfo do
  @moduledoc """
  AH4: when each account last opened a session on the instance, and when it was created, for the
  composition root: the member page of a network shows it to the admin of that network only. Internal:
  only the system actor runs it, so no role and no API key can read it.

  `input`: `actor`, `user_ids`. Returns `{:ok, %{user_id => %{last_login_at, created_at}}}`; `last_login_at`
  is `nil` for an account that has never signed in.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Permissions

  @permission Permissions.fetch!("accounts.user.read_login_info")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission) do
      {:ok, deps.repository.login_info(Enum.flat_map(input[:user_ids] || [], &user_id/1))}
    end
  end

  defp user_id(value) do
    case UserId.new(value) do
      {:ok, id} -> [id]
      _ -> []
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
