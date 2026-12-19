defmodule Tejente.Accounts.Users.GrantRoleByEmailTest do
  # AUTH3: the operator grants a role knowing only the e-mail.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Deps, Mothers}
  alias Tejente.Accounts.Users.Application.GrantRoleByEmail
  alias Tejente.AccountsContracts.UserRoleGranted
  alias Tejente.Shared.Actor

  setup do: {:ok, deps: Deps.users()}

  test "AUTH3 grants the role to the account with that e-mail, whatever its case", %{deps: deps} do
    user = Mothers.registered_user([], deps)

    assert :ok =
             GrantRoleByEmail.run(
               %{actor: Actor.system(), email: String.upcase(user.email), role: "operator"},
               deps
             )

    assert [_registered, %UserRoleGranted{role: "operator"}] =
             Tejente.EventBus.InMemory.published()
  end

  test "AUTH3 an unknown e-mail, an unknown role and a caller without permission are refused", %{
    deps: deps
  } do
    user = Mothers.registered_user([], deps)
    admin = Actor.system()

    assert {:error, {:not_found, _, _}} =
             GrantRoleByEmail.run(
               %{actor: admin, email: "nobody@example.com", role: "operator"},
               deps
             )

    assert {:error, {:unknown_role, "pilot"}} =
             GrantRoleByEmail.run(%{actor: admin, email: user.email, role: "pilot"}, deps)

    assert {:error, {:invalid, _, _}} =
             GrantRoleByEmail.run(%{actor: admin, email: "not an email", role: "operator"}, deps)

    assert {:error, {:forbidden, "accounts.user.manage_roles"}} =
             GrantRoleByEmail.run(
               %{actor: Actor.user(user.id, []), email: user.email, role: "operator"},
               deps
             )
  end
end
