defmodule Tejente.Accounts.Users.Application.RevokeRole do
  @moduledoc "AUTH3: revokes a configured role; needs `accounts.user.manage_roles`."
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.{Permissions, Roles}
  alias Tejente.Accounts.Users.Domain.{Role, User}

  @permission Permissions.fetch!("accounts.user.manage_roles")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission),
         {:ok, user_id} <- UserId.new(input[:user_id]),
         {:ok, role} <- Role.new(input[:role]),
         :ok <- known(role) do
      deps.transaction.run(fn -> change(deps, user_id, role) end)
    end
  end

  defp known(role),
    do:
      if(Roles.known_role?(Role.value(role)),
        do: :ok,
        else: {:error, {:unknown_role, role.value}}
      )

  defp change(deps, user_id, role) do
    case deps.repository.search(user_id) do
      nil ->
        {:error, {:not_found, User, user_id.value}}

      user ->
        {user, events} = User.revoke_role(user, role)
        Tejente.Shared.UseCase.save_and_publish(deps, user, events)
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
