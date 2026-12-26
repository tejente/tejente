defmodule Tejente.Accounts.Users.Application.UserUseCasesTest do
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Clock, Deps, Mothers}

  alias Tejente.Accounts.Users.Application.{
    CheckPlatformAccount,
    FindActorBySessionToken,
    GrantRole,
    LogIn,
    LogOut,
    RegisterUser,
    RevokeRole,
    Roles
  }

  alias Tejente.AccountsContracts.{UserRegistered, UserRoleGranted}
  alias Tejente.Shared.Actor

  setup do
    {:ok, deps: Deps.users()}
  end

  describe "RegisterUser (AUTH1)" do
    test "registers with a hashed password and publishes UserRegistered", %{deps: deps} do
      input = Mothers.register_input()
      assert :ok = RegisterUser.run(input, deps)
      assert [%UserRegistered{user_id: id}] = Tejente.EventBus.InMemory.published()
      assert id == input.id
    end

    test "rejects a taken email (case-insensitive) and invalid input", %{deps: deps} do
      input = Mothers.register_input(email: "ana@example.com")
      :ok = RegisterUser.run(input, deps)

      assert {:error, {:email_taken, "ana@example.com"}} =
               RegisterUser.run(Mothers.register_input(email: "ANA@example.com"), deps)

      assert {:error, {:invalid, Tejente.Accounts.Users.Domain.Password, :password_length}} =
               RegisterUser.run(Mothers.register_input(password: "short"), deps)
    end
  end

  describe "RegisterUser with what was accepted (LT12)" do
    test "LT12 it is recorded for the new account, with the date of now" do
      shown = %{number: 3, hash: "h", locale: "es"}
      input = Mothers.register_input(acceptance: shown)
      assert :ok = RegisterUser.run(input, Deps.users())
      assert_received {:acceptance, id, ^shown, %DateTime{}}
      assert id == input.id
    end

    test "LT12 without one, or when the account is refused, nothing is recorded" do
      deps = Deps.users()
      input = Mothers.register_input()
      assert :ok = RegisterUser.run(input, deps)

      again = Mothers.register_input(email: input.email, acceptance: %{number: 1})
      assert {:error, {:email_taken, _}} = RegisterUser.run(again, deps)
      refute_received {:acceptance, _, _, _}
    end
  end

  describe "RegisterUser.check (ON15)" do
    test "ON15 says what registering would refuse in the values, and writes nothing", %{
      deps: deps
    } do
      assert :ok = RegisterUser.check(%{email: " Ana@Example.com ", password: "a long password"})
      assert :ok = RegisterUser.check(%{email: "ana@example.com"})

      assert {:error, {:invalid, Tejente.Accounts.Users.Domain.Email, _}} =
               RegisterUser.check(%{email: "ana"})

      assert {:error, {:invalid, Tejente.Accounts.Users.Domain.Password, :password_length}} =
               RegisterUser.check(%{email: "ana@example.com", password: "short"})

      assert {:error, {:invalid, Tejente.Accounts.Users.Domain.Password, :type}} =
               RegisterUser.check(%{email: "ana@example.com", password: nil})

      assert Tejente.EventBus.InMemory.published() == []
      assert :ok = RegisterUser.run(Mothers.register_input(), deps)
    end
  end

  describe "LogIn / FindActorBySessionToken / LogOut (AUTH2)" do
    test "valid credentials give a token that resolves to a user actor", %{deps: deps} do
      user = Mothers.registered_user(["operator"], deps)

      assert {:ok, token} = LogIn.run(%{email: user.email, password: user.password}, deps)

      assert {:ok, %Actor{kind: :user, id: id, permissions: perms}} =
               FindActorBySessionToken.run(%{token: token}, deps)

      assert id == user.id

      assert MapSet.equal?(
               perms,
               MapSet.new(["ops.outbox.manage" | Roles.implicit_permissions()])
             )

      assert :ok = LogOut.run(%{token: token}, deps)
      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: token}, deps)
    end

    test "wrong password, unknown email and garbage are all :invalid_credentials", %{deps: deps} do
      user = Mothers.registered_user([], deps)

      for input <- [
            %{email: user.email, password: "wrong password!!"},
            %{email: "nobody@example.com", password: user.password},
            %{email: nil, password: nil}
          ] do
        assert {:error, :invalid_credentials} = LogIn.run(input, deps)
      end
    end

    test "sessions expire after the configured validity", %{deps: deps} do
      user = Mothers.registered_user([], deps)
      {:ok, token} = LogIn.run(%{email: user.email, password: user.password}, deps)

      Clock.advance(Roles.session_validity_days() + 1, :day)
      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: token}, deps)
    end
  end

  describe "GrantRole / RevokeRole (AUTH3)" do
    test "needs accounts.user.manage_roles and a configured role", %{deps: deps} do
      user = Mothers.registered_user([], deps)
      input = %{user_id: user.id, role: "operator"}

      assert {:error, {:forbidden, "accounts.user.manage_roles"}} =
               GrantRole.run(
                 Map.put(input, :actor, Actor.user(user.id, ["ops.outbox.manage"])),
                 deps
               )

      admin = Actor.user("admin", :all)
      assert :ok = GrantRole.run(Map.put(input, :actor, admin), deps)

      assert [_registered, %UserRoleGranted{role: "operator"}] =
               Tejente.EventBus.InMemory.published()

      assert {:error, {:unknown_role, "pilot"}} =
               GrantRole.run(%{input | role: "pilot"} |> Map.put(:actor, admin), deps)
    end

    test "a revoked role takes effect on the next request", %{deps: deps} do
      user = Mothers.registered_user(["operator"], deps)
      {:ok, token} = LogIn.run(%{email: user.email, password: user.password}, deps)

      :ok = RevokeRole.run(%{user_id: user.id, role: "operator", actor: Actor.system()}, deps)

      assert {:ok, %Actor{permissions: perms}} =
               FindActorBySessionToken.run(%{token: token}, deps)

      assert MapSet.equal?(perms, MapSet.new(Roles.implicit_permissions()))
      refute "ops.outbox.manage" in perms
    end
  end

  describe "Roles" do
    test "permissions are the union of the roles; admin is :all" do
      assert Roles.permissions_for(["admin", "operator"]) == :all
      assert MapSet.size(Roles.permissions_for([])) == 0
    end

    test "validate/2 rejects permissions nobody declares" do
      assert :ok = Roles.validate(%{"a" => ["x.y.z"], "b" => :all}, ["x.y.z"])
      assert {:error, [{"a", "x.y.w"}]} = Roles.validate(%{"a" => ["x.y.w"]}, ["x.y.z"])
    end
  end

  describe "platform accounts (AUTH21)" do
    test "AUTH21 no role is granted to an account that is in a network", %{deps: deps} do
      user = Mothers.registered_user([], deps)
      Tejente.Accounts.Test.InMemoryNetworkMemberships.join(user.id)
      id = user.id

      assert {:error, {:account_in_network, ^id}} =
               GrantRole.run(%{user_id: id, role: "operator", actor: Actor.system()}, deps)

      assert {:ok, false} = platform?(id, deps)
    end

    test "AUTH21 granting a role the account already has stays a no-op", %{deps: deps} do
      user = Mothers.registered_user(["operator"], deps)
      Tejente.Accounts.Test.InMemoryNetworkMemberships.join(user.id)

      assert :ok =
               GrantRole.run(%{user_id: user.id, role: "operator", actor: Actor.system()}, deps)
    end

    test "AUTH21 an account with a configured role is a platform one, and only the system asks",
         %{deps: deps} do
      plain = Mothers.registered_user([], deps)
      staff = Mothers.registered_user(["operator"], deps)

      assert {:ok, false} = platform?(plain.id, deps)
      assert {:ok, true} = platform?(staff.id, deps)

      assert {:error, {:forbidden, "accounts.user.check_platform"}} =
               CheckPlatformAccount.run(
                 %{user_id: staff.id, actor: Actor.user(staff.id, Roles.implicit_permissions())},
                 deps
               )
    end
  end

  describe "who writes the roles (AUTH21)" do
    test "AUTH21 a stale save neither restores a revoked role nor erases a granted one", %{
      deps: deps
    } do
      user = Mothers.registered_user(["operator"], deps)
      id = Tejente.Accounts.Shared.Domain.UserId.new!(user.id)
      change = %{user_id: user.id, role: "operator", actor: Actor.system()}

      with_role = deps.repository.search(id)
      :ok = RevokeRole.run(change, deps)
      :ok = deps.repository.save(with_role)
      assert deps.repository.search(id).roles == []

      without_role = deps.repository.search(id)
      :ok = GrantRole.run(change, deps)
      :ok = deps.repository.save(without_role)
      assert deps.repository.search(id).roles == ["operator"]
    end

    test "AUTH21 revoking takes the lock of the account too", %{deps: deps} do
      user = Mothers.registered_user([], deps)

      :ok = RevokeRole.run(%{user_id: user.id, role: "operator", actor: Actor.system()}, deps)

      assert user.id in Tejente.Accounts.Test.InMemoryAccountLock.locked()
    end
  end

  defp platform?(id, deps),
    do: CheckPlatformAccount.run(%{user_id: id, actor: Actor.system()}, deps)
end
