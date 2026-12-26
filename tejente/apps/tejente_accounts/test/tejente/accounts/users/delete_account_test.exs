defmodule Tejente.Accounts.Users.DeleteAccountTest do
  # OR15: the account of who created a network that ended goes, unless something else needs it.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Shared.Domain.UserId

  alias Tejente.Accounts.Test.{
    Deps,
    InMemoryAccountConnections,
    InMemoryNetworkMemberships,
    InMemoryUserRepository,
    Mothers
  }

  alias Tejente.Accounts.Users.Application.DeleteAccount
  alias Tejente.AccountsContracts.UserDeleted
  alias Tejente.Shared.Actor

  setup do: {:ok, deps: Deps.users()}

  defp delete(id, deps, actor \\ Actor.system()),
    do: DeleteAccount.run(%{actor: actor, user_id: id}, deps)

  defp there?(id), do: InMemoryUserRepository.search(UserId.new!(id)) != nil

  test "OR15 an account in no network goes with what it let in, and says so with its id", %{
    deps: deps
  } do
    user = Mothers.registered_user([], deps)
    assert delete(user.id, deps) == {:ok, :deleted}
    refute there?(user.id)
    assert InMemoryAccountConnections.deleted() == [user.id]
    assert %UserDeleted{user_id: user.id} in Tejente.EventBus.InMemory.published()

    # once more changes nothing, and the e-mail is free
    assert delete(user.id, deps) == {:ok, :gone}
    assert InMemoryAccountConnections.deleted() == [user.id]
    again = %{Mothers.register_input() | email: user.email}
    assert :ok = Tejente.Accounts.Users.Application.RegisterUser.run(again, deps)
  end

  test "OR15 it stays while it is in a network, and when it is a platform account", %{deps: deps} do
    member = Mothers.registered_user([], deps)
    InMemoryNetworkMemberships.join(member.id)
    staff = Mothers.registered_user(["operator"], deps)

    for %{id: id} <- [member, staff] do
      assert delete(id, deps) == {:ok, :kept}
      assert there?(id)
    end

    assert InMemoryAccountConnections.deleted() == []
  end

  test "OR15 nobody but the system deletes an account", %{deps: deps} do
    user = Mothers.registered_user([], deps)

    for actor <- [Actor.user(user.id, []), Actor.user("root", ["accounts.user.manage_roles"])] do
      assert {:error, {:forbidden, "accounts.user.delete"}} = delete(user.id, deps, actor)
    end

    assert there?(user.id)
  end
end
