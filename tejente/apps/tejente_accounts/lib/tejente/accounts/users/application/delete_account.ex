defmodule Tejente.Accounts.Users.Application.DeleteAccount do
  @moduledoc """
  OR15: deletes an account that no longer belongs to any network, with its sessions, API keys, OAuth connections,
  codes and requests; its e-mail may register again. Only the system runs it (`accounts.user.delete` is internal).
  `input`: `actor`, `user_id`.

  `{:ok, :deleted}`; `{:ok, :kept}` for a platform account (AUTH21) and for a member of a network that is not deleted,
  suspended ones included; `{:ok, :gone}` when there is none, so repeating it changes nothing. It asks with the
  account locked, so nobody joins a network or gains a role in between.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.{Permissions, Roles}
  alias Tejente.Accounts.Users.Domain.User

  @permission Permissions.fetch!("accounts.user.delete")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission),
         {:ok, user_id} <- UserId.new(input[:user_id]),
         do: deps.transaction.run(fn -> delete(deps, user_id) end)
  end

  defp delete(deps, user_id) do
    :ok = deps.account_lock.lock(user_id.value)
    user = deps.repository.search(user_id)

    cond do
      is_nil(user) -> {:ok, :gone}
      Enum.any?(user.roles, &Roles.known_role?/1) -> {:ok, :kept}
      deps.network_memberships.member?(user_id.value) -> {:ok, :kept}
      true -> erase(deps, user)
    end
  end

  defp erase(deps, user) do
    {user, events} = User.delete(user)
    :ok = deps.connections.delete_all(user.id.value)
    :ok = deps.repository.delete(user)

    with :ok <- deps.event_bus.publish(events), do: {:ok, :deleted}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
