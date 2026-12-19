defmodule Tejente.Accounts.Users.Application.UserUseCasesTest do
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Clock, Deps, Mothers}

  alias Tejente.Accounts.Users.Application.{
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
end
