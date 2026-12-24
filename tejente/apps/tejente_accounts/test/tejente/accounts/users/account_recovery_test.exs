defmodule Tejente.Accounts.Users.AccountRecoveryTest do
  # AUTH12..AUTH15: temporary passwords, the forced change, changing one's own and the reset by an admin.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Test.{Clock, Deps, Generators, Mothers}

  alias Tejente.Accounts.Users.Application.{
    ChangePassword,
    ChangeTemporaryPassword,
    CreateTemporaryUser,
    FindActorBySessionToken,
    LogIn,
    ResetPassword
  }

  alias Tejente.AccountsContracts.{PasswordChanged, PasswordReset, UserCreatedByAdmin}
  alias Tejente.Shared.Actor

  @create "accounts.user.create_temporary"
  @reset "accounts.user.reset_password"

  setup do
    {:ok, deps: Deps.users()}
  end

  defp admin(permissions), do: Actor.user(Generators.random_uuid(), permissions)

  defp create(deps, overrides \\ %{}) do
    input =
      Map.merge(
        %{
          actor: admin([@create]),
          id: Generators.random_uuid(),
          email: Mothers.email()
        },
        overrides
      )

    {input, CreateTemporaryUser.run(input, deps)}
  end

  defp events, do: Tejente.EventBus.InMemory.published()
  defp only(type), do: Enum.filter(events(), &match?(%^type{}, &1))

  describe "CreateTemporaryUser (AUTH14)" do
    test "creates the account with a generated password, shown once and kept only as a hash", %{
      deps: deps
    } do
      {input, result} = create(deps)

      assert {:ok, %{user_id: id, temporary_password: password, valid_until: until}} = result
      assert id == input.id
      assert password == Tejente.Accounts.Test.FixedGenerator.first()
      assert DateTime.diff(until, Clock.utc_now(), :day) == 7

      user = deps.repository.search(Tejente.Accounts.Shared.Domain.UserId.new!(id))
      assert user.must_change_password
      assert user.temporary_until == until
      refute password in [user.hashed_password]
      assert user.hashed_password == "plain:" <> password
    end

    test "records who did it and to whom, never the password", %{deps: deps} do
      {input, {:ok, %{temporary_password: password}}} = create(deps)

      assert [%UserCreatedByAdmin{user_id: id, by: by}] = events()
      assert id == input.id and by == input.actor.id
      refute inspect(events()) =~ password
    end

    test "needs the permission, a free e-mail and no more than the e-mail and the id", %{
      deps: deps
    } do
      assert {:error, {:forbidden, @create}} =
               elem(create(deps, %{actor: admin([@reset])}), 1)

      {input, {:ok, _}} = create(deps)

      assert {:error, {:email_taken, _}} =
               elem(create(deps, %{email: String.upcase(input.email)}), 1)

      assert {:error, {:forbidden, @create}} = elem(create(deps, %{actor: Actor.anonymous()}), 1)
    end
  end

  describe "ResetPassword and instance accounts (AUTH20)" do
    alias Tejente.Accounts.Users.Domain.Role

    test "AUTH22 nobody resets an account that holds an instance role, whatever they hold", %{
      deps: deps
    } do
      {input, {:ok, %{temporary_password: first}}} = create(deps)
      id = Tejente.Accounts.Shared.Domain.UserId.new!(input.id)
      user = deps.repository.search(id)

      {staff, _} =
        Tejente.Accounts.Users.Domain.User.grant_role(user, Role.new!("instance_admin"))

      :ok = deps.repository.save_roles(staff)

      reset = fn permissions ->
        ResetPassword.run(
          %{
            actor: admin(permissions),
            user_id: input.id,
            network: "estudio",
            networks: ["estudio"]
          },
          deps
        )
      end

      assert {:error, {:forbidden, :instance_account}} = reset.([@reset])
      assert deps.repository.search(id).hashed_password == "plain:" <> first
      assert {:error, {:forbidden, :instance_account}} = reset.(:all)
      assert deps.repository.search(id).hashed_password == "plain:" <> first
    end
  end

  describe "the forced change (AUTH12)" do
    setup %{deps: deps} do
      {input, {:ok, %{temporary_password: password}}} = create(deps)
      {:ok, input: input, temporary: password}
    end

    test "signing in with the temporary password gives a session that is no session", ctx do
      assert {:password_change_required, token} =
               LogIn.run(%{email: ctx.input.email, password: ctx.temporary}, ctx.deps)

      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: token}, ctx.deps)
    end

    test "choosing a new password replaces the temporary one and enters with a normal session",
         ctx do
      {:password_change_required, token} =
        LogIn.run(%{email: ctx.input.email, password: ctx.temporary}, ctx.deps)

      assert {:ok, session} =
               ChangeTemporaryPassword.run(
                 %{token: token, new_password: "my own long phrase"},
                 ctx.deps
               )

      assert {:ok, %Actor{kind: :user, id: id}} =
               FindActorBySessionToken.run(%{token: session}, ctx.deps)

      assert id == ctx.input.id

      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: ctx.input.email, password: ctx.temporary}, ctx.deps)

      assert {:ok, _} =
               LogIn.run(%{email: ctx.input.email, password: "my own long phrase"}, ctx.deps)

      # the restricted token is spent
      assert {:error, :invalid_token} =
               ChangeTemporaryPassword.run(
                 %{token: token, new_password: "another long phrase"},
                 ctx.deps
               )

      assert Enum.any?(events(), &match?(%PasswordChanged{forced: true}, &1))
    end

    test "the new password must be valid and not the temporary one", ctx do
      {:password_change_required, token} =
        LogIn.run(%{email: ctx.input.email, password: ctx.temporary}, ctx.deps)

      assert {:error, {:invalid, Tejente.Accounts.Users.Domain.Password, :password_length}} =
               ChangeTemporaryPassword.run(%{token: token, new_password: "short"}, ctx.deps)

      assert {:error, :same_password} =
               ChangeTemporaryPassword.run(%{token: token, new_password: ctx.temporary}, ctx.deps)
    end

    test "the temporary password is one use and ends after seven days", ctx do
      Clock.advance(8 * 86_400, :second)

      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: ctx.input.email, password: ctx.temporary}, ctx.deps)
    end

    test "the restricted session lasts an hour", ctx do
      {:password_change_required, token} =
        LogIn.run(%{email: ctx.input.email, password: ctx.temporary}, ctx.deps)

      Clock.advance(61 * 60, :second)

      assert {:error, :invalid_token} =
               ChangeTemporaryPassword.run(
                 %{token: token, new_password: "my own long phrase"},
                 ctx.deps
               )
    end

    test "a token of a normal session cannot change a temporary password", ctx do
      other = Mothers.registered_user([], ctx.deps)
      {:ok, normal} = LogIn.run(%{email: other.email, password: other.password}, ctx.deps)

      assert {:error, :invalid_token} =
               ChangeTemporaryPassword.run(
                 %{token: normal, new_password: "my own long phrase"},
                 ctx.deps
               )
    end
  end

  describe "ChangePassword (AUTH13)" do
    setup %{deps: deps} do
      user = Mothers.registered_user([], deps)
      {:ok, current} = LogIn.run(%{email: user.email, password: user.password}, deps)
      {:ok, other} = LogIn.run(%{email: user.email, password: user.password}, deps)
      {:ok, user: user, current: current, other: other}
    end

    defp change(ctx, overrides) do
      ChangePassword.run(
        Map.merge(
          %{
            actor: Actor.user(ctx.user.id, []),
            current_password: ctx.user.password,
            new_password: "a brand new passphrase",
            session_token: ctx.current
          },
          overrides
        ),
        ctx.deps
      )
    end

    test "needs the current password and says nothing about which part failed", ctx do
      assert {:error, :invalid_credentials} = change(ctx, %{current_password: "wrong password!!"})
      assert {:error, {:invalid, _, :password_length}} = change(ctx, %{new_password: "short"})

      assert {:ok, _} = LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)
    end

    test "keeps the current session and closes the others unless asked not to", ctx do
      assert :ok = change(ctx, %{})

      assert {:ok, _} = FindActorBySessionToken.run(%{token: ctx.current}, ctx.deps)
      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: ctx.other}, ctx.deps)

      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)

      assert {:ok, _} =
               LogIn.run(%{email: ctx.user.email, password: "a brand new passphrase"}, ctx.deps)
    end

    test "can leave the other sessions open", ctx do
      assert :ok = change(ctx, %{close_others: false})
      assert {:ok, _} = FindActorBySessionToken.run(%{token: ctx.other}, ctx.deps)
    end

    test "only a person changes their password, and only their own", ctx do
      assert {:error, {:forbidden, :user}} = change(ctx, %{actor: Actor.anonymous()})
      assert {:error, {:forbidden, :user}} = change(ctx, %{actor: Actor.system()})
    end

    test "publishes the change with ids only", ctx do
      assert :ok = change(ctx, %{})
      assert [%PasswordChanged{user_id: id, forced: false}] = only(PasswordChanged)
      assert id == ctx.user.id
      refute inspect(events()) =~ "a brand new passphrase"
    end
  end

  describe "ResetPassword (AUTH15)" do
    setup %{deps: deps} do
      user = Mothers.registered_user([], deps)
      {:ok, session} = LogIn.run(%{email: user.email, password: user.password}, deps)
      {:ok, user: user, session: session, net: "acme"}
    end

    defp reset(ctx, permissions, overrides \\ %{}) do
      ResetPassword.run(
        Map.merge(
          %{
            actor: admin(permissions),
            user_id: ctx.user.id,
            network: ctx.net,
            networks: [ctx.net],
            revoke_agents: false
          },
          overrides
        ),
        ctx.deps
      )
    end

    test "gives a temporary password, ends the old one and closes every session", ctx do
      assert {:ok, %{temporary_password: password}} = reset(ctx, [@reset])

      assert {:error, :invalid_token} =
               FindActorBySessionToken.run(%{token: ctx.session}, ctx.deps)

      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)

      assert {:password_change_required, _} =
               LogIn.run(%{email: ctx.user.email, password: password}, ctx.deps)
    end

    test "a network admin resets only a person who belongs to no other network", ctx do
      assert {:error, {:forbidden, :user_in_other_networks}} =
               reset(ctx, [@reset], %{networks: ["acme", "globex"]})

      assert {:error, {:forbidden, :user_in_other_networks}} =
               reset(ctx, [@reset], %{networks: ["globex"]})

      assert {:error, {:forbidden, :user_in_other_networks}} =
               reset(ctx, [@reset], %{networks: []})

      # nothing changed
      assert {:ok, _} = LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)
      assert {:ok, _} = FindActorBySessionToken.run(%{token: ctx.session}, ctx.deps)
    end

    test "AUTH22 nobody resets a person of another network, whatever they hold", ctx do
      assert {:error, {:forbidden, :user_in_other_networks}} =
               reset(ctx, :all, %{network: nil, networks: ["acme", "globex"]})

      assert {:ok, _} = LogIn.run(%{email: ctx.user.email, password: ctx.user.password}, ctx.deps)
    end

    test "without either permission, or for somebody who does not exist, it fails", ctx do
      assert {:error, {:forbidden, @reset}} = reset(ctx, [@create])
      assert {:error, {:forbidden, @reset}} = reset(ctx, [], %{actor: Actor.anonymous()})

      assert {:error, {:not_found, _, _}} =
               reset(ctx, [@reset], %{user_id: Generators.random_uuid()})
    end

    test "records who did it, to whom and whether the agents went too; never the password", ctx do
      assert {:ok, %{temporary_password: password}} = reset(ctx, [@reset], %{revoke_agents: true})

      assert [%PasswordReset{user_id: id, by: by, agents_revoked: true}] = only(PasswordReset)
      assert id == ctx.user.id and is_binary(by)
      refute inspect(events()) =~ password
    end

    test "after a reset the person must choose their own password", ctx do
      {:ok, %{temporary_password: password}} = reset(ctx, [@reset])

      {:password_change_required, token} =
        LogIn.run(%{email: ctx.user.email, password: password}, ctx.deps)

      assert {:ok, _} =
               ChangeTemporaryPassword.run(
                 %{token: token, new_password: "my own long phrase"},
                 ctx.deps
               )
    end
  end
end
