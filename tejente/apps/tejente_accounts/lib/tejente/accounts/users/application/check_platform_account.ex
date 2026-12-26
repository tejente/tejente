defmodule Tejente.Accounts.Users.Application.CheckPlatformAccount do
  @moduledoc """
  AUTH21: whether an account holds any configured role, for the composition root to answer `networks`
  (ADR-032, amendment). Only the system asks (`accounts.user.check_platform` is internal), so nobody can
  probe accounts with it. `input`: `actor`, `user_id`. An unknown account is not a platform one.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.{Permissions, Roles}

  @permission Permissions.fetch!("accounts.user.check_platform")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission),
         {:ok, user_id} <- UserId.new(input[:user_id]) do
      case deps.repository.search(user_id) do
        nil -> {:ok, false}
        user -> {:ok, Enum.any?(user.roles, &Roles.known_role?/1)}
      end
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
