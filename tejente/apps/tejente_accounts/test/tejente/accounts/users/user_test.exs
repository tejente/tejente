defmodule Tejente.Accounts.Users.Domain.UserTest do
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Domain.{Email, Password, Role, SessionToken, User}
  alias Tejente.AccountsContracts.{UserRegistered, UserRoleGranted, UserRoleRevoked}

  @id "8c1a7a52-4c4b-4f6e-9a3e-1f0b2c3d4e5f"

  test "AUTH1 register records UserRegistered with ids only" do
    {user, events} = User.register(UserId.new!(@id), Email.new!(" Ana@Example.COM "), "h")
    assert user.email.value == "ana@example.com"
    assert events == [%UserRegistered{user_id: @id}]
  end

  test "AUTH3 grant/revoke roles, no-op when unchanged" do
    {user, _} = User.register(UserId.new!(@id), Email.new!("a@b.co"), "h")

    {user, [%UserRoleGranted{role: "operator"}]} =
      User.grant_role(user, Role.new!("operator"))

    assert {^user, []} = User.grant_role(user, Role.new!("operator"))
    assert user.roles == ["operator"]

    {user, [%UserRoleRevoked{role: "operator"}]} =
      User.revoke_role(user, Role.new!("operator"))

    assert {^user, []} = User.revoke_role(user, Role.new!("operator"))
  end

  test "value objects validate email, password and role" do
    assert {:error, {:invalid, Email, :format}} = Email.new("not-an-email")
    assert {:error, {:invalid, Password, :password_length}} = Password.new("short")
    assert {:ok, password} = Password.new("long enough secret")
    refute inspect(password) =~ "secret"
    assert {:error, {:invalid, Role, :format}} = Role.new("Admin!")
  end

  test "AUTH2 session tokens: the client gets a token, only its hash is kept" do
    {token, session} = SessionToken.build(UserId.new!(@id), "session", DateTime.utc_now())
    assert {:ok, hash} = SessionToken.hash(token)
    assert hash == session.token_hash
    refute session.token_hash =~ token
    assert SessionToken.hash("garbage") == :error
  end
end
