defmodule Tejente.Accounts.Users.Application.GrantRole do
  @moduledoc """
  AUTH3: grants a configured role; needs `accounts.user.manage_roles`. A member of a network gets none,
  `{:error, {:account_in_network, user_id}}` (AUTH21): the account is locked, then asked about. Granting a
  role the account already has changes nothing, as before.
  """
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
    :ok = deps.account_lock.lock(UserId.value(user_id))

    case deps.repository.search(user_id) do
      nil ->
        {:error, {:not_found, User, user_id.value}}

      user ->
        with :ok <- outside_networks(deps, user, role), do: grant(deps, user, role)
    end
  end

  defp grant(deps, user, role) do
    {user, events} = User.grant_role(user, role)
    with :ok <- deps.repository.save_roles(user), do: deps.event_bus.publish(events)
  end

  defp outside_networks(deps, user, role) do
    id = UserId.value(user.id)

    if Role.value(role) not in user.roles and deps.network_memberships.member?(id),
      do: {:error, {:account_in_network, id}},
      else: :ok
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
