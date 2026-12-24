defmodule TejenteWeb.AccountsAdminTest do
  # AUTH14, AUTH15 (redesign F1): the composition that creates an account with a temporary password and
  # resets a lost one. `networks` says who may and whether the name is free; `accounts` makes the password;
  # the web never touches a password.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.FindActorByApiKey
  alias Tejente.Accounts.Users.Application.{FindActorBySessionToken, FindUserIdByEmail, LogIn}
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias Tejente.Shared.Actor
  alias TejenteWeb.AccountsAdmin
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers}

  setup do
    McpHelpers.create_network("estudio", [])
    McpHelpers.create_network("globex", [])
    McpHelpers.seed_roles("estudio", ["role:comercial"])
    McpHelpers.seed_roles("globex", ["role:comercial"])

    boss = AuthHelpers.create_user()
    McpHelpers.add_member("estudio", boss, "jefa", [], true)

    plain = AuthHelpers.create_user()
    McpHelpers.add_member("estudio", plain, "ana", [])

    %{boss: boss.actor, plain: plain.actor, boss_user: boss, plain_user: plain}
  end

  defp fields(overrides \\ %{}) do
    Map.merge(
      %{
        email: "pablo-#{System.unique_integer([:positive])}@example.com",
        actor_id: "pablo-#{System.unique_integer([:positive])}",
        kind: :person,
        roles: ["role:comercial"],
        admin: false
      },
      overrides
    )
  end

  defp member(network, actor_id) do
    {:ok, %{members: members}} = ListDirectory.run(%{actor: Actor.system(), network: network})
    Enum.find(members, &(&1.actor_id == actor_id))
  end

  describe "create (AUTH14)" do
    test "a network admin creates the account with a temporary password and the person is a member",
         %{boss: boss} do
      f = fields(%{admin: true})

      assert {:ok, %{outcome: :created, temporary_password: password, valid_until: %DateTime{}}} =
               AccountsAdmin.create(boss, "estudio", f)

      assert password =~ ~r/^([a-z]{4,7}-){4}\d{3}$/

      {:ok, members} =
        Tejente.Networks.Memberships.Application.ListMembers.run(%{
          actor: boss,
          network: "estudio"
        })

      assert %{roles: ["role:comercial"], admin: true} =
               Enum.find(members, &(&1.actor_id == f.actor_id))

      assert {:password_change_required, _} = LogIn.run(%{email: f.email, password: password})
    end

    test "an e-mail that already has an account only joins the network and keeps its password", %{
      boss: boss
    } do
      other = AuthHelpers.create_user()
      f = fields(%{email: other.email})

      assert {:ok, %{outcome: :joined, temporary_password: nil}} =
               AccountsAdmin.create(boss, "estudio", f)

      assert member("estudio", f.actor_id)
      assert {:ok, _} = LogIn.run(%{email: other.email, password: other.password})
      assert {:ok, _} = FindActorBySessionToken.run(%{token: other.token})
    end

    test "a name already taken creates no account", %{boss: boss} do
      f = fields(%{actor_id: "ana"})

      assert {:error, :actor_taken} = AccountsAdmin.create(boss, "estudio", f)

      assert {:error, {:not_found, _, _}} =
               FindUserIdByEmail.run(%{actor: Actor.system(), email: f.email})
    end

    test "invalid fields create no account", %{boss: boss} do
      for bad <- [%{actor_id: "Not A Name!"}, %{roles: ["no-prefix"]}, %{email: "not-an-email"}] do
        f = fields(bad)
        assert {:error, _} = AccountsAdmin.create(boss, "estudio", f)

        if bad[:email] == nil,
          do:
            assert(
              {:error, {:not_found, _, _}} =
                FindUserIdByEmail.run(%{actor: Actor.system(), email: f.email})
            )
      end
    end

    test "somebody who is not an admin of the network cannot, nor can an admin of another", %{
      plain: plain,
      boss: boss
    } do
      assert {:error, {:forbidden, :network_admin}} =
               AccountsAdmin.create(plain, "estudio", fields())

      assert {:error, {:forbidden, :network_admin}} =
               AccountsAdmin.create(boss, "globex", fields())
    end

    test "AUTH22 neither the instance account nor the platform admin creates in a network" do
      for role <- ["instance_admin", "admin"] do
        outsider = AuthHelpers.create_user([role]).actor
        f = fields()

        assert {:error, {:forbidden, :network_admin}} =
                 AccountsAdmin.create(outsider, "estudio", f)

        refute member("estudio", f.actor_id)

        assert {:error, {:not_found, _, _}} =
                 FindUserIdByEmail.run(%{actor: Actor.system(), email: f.email})
      end
    end
  end

  describe "preview (AUTH15)" do
    test "it says whether the admin may reset, before trying", %{boss: boss, plain_user: plain} do
      assert {:ok, %{actor_id: "ana", can_reset: true, other_networks: 0}} =
               AccountsAdmin.preview(boss, "estudio", "ana")

      McpHelpers.add_member("globex", plain, "ana-g", [])

      assert {:ok, %{can_reset: false, other_networks: 1}} =
               AccountsAdmin.preview(boss, "estudio", "ana")

      # AUTH22
      for role <- ["instance_admin", "admin"] do
        outsider = AuthHelpers.create_user([role]).actor

        assert {:error, {:forbidden, :network_admin}} =
                 AccountsAdmin.preview(outsider, "estudio", "ana")
      end

      assert {:error, {:not_found, _, _}} = AccountsAdmin.preview(boss, "estudio", "nadie")

      assert {:error, {:forbidden, :network_admin}} =
               AccountsAdmin.preview(plain.actor, "estudio", "jefa")
    end
  end

  describe "reset (AUTH15)" do
    setup %{plain_user: plain}, do: %{session: plain.token}

    defp mint_key(user, network) do
      {:ok, %{token: token}} =
        Tejente.Accounts.ApiKeys.Application.CreateApiKey.run(%{
          id: Ecto.UUID.generate(),
          name: "agente de ana",
          permissions: ["knowledge.claim.read"],
          network: network,
          actor: user.actor
        })

      token
    end

    test "a network admin resets a member who belongs to no other network", ctx do
      assert {:ok, %{temporary_password: password, agents_revoked: false}} =
               AccountsAdmin.reset(ctx.boss, "estudio", "ana", false)

      assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: ctx.session})

      assert {:error, :invalid_credentials} =
               LogIn.run(%{email: ctx.plain_user.email, password: ctx.plain_user.password})

      assert {:password_change_required, _} =
               LogIn.run(%{email: ctx.plain_user.email, password: password})
    end

    test "a network admin cannot reset a person who belongs to another network too", ctx do
      McpHelpers.add_member("globex", ctx.plain_user, "ana-g", [])

      assert {:error, {:forbidden, :user_in_other_networks}} =
               AccountsAdmin.reset(ctx.boss, "estudio", "ana", false)

      assert {:ok, _} = FindActorBySessionToken.run(%{token: ctx.session})

      assert {:ok, _} =
               LogIn.run(%{email: ctx.plain_user.email, password: ctx.plain_user.password})
    end

    test "AUTH22 neither the instance account nor the platform admin resets anybody", ctx do
      for role <- ["instance_admin", "admin"] do
        outsider = AuthHelpers.create_user([role]).actor

        assert {:error, {:forbidden, :network_admin}} =
                 AccountsAdmin.reset(outsider, "estudio", "ana", true)
      end

      assert {:ok, _} = FindActorBySessionToken.run(%{token: ctx.session})

      assert {:ok, _} =
               LogIn.run(%{email: ctx.plain_user.email, password: ctx.plain_user.password})
    end

    test "only an admin of the network, and only for one of its members", ctx do
      assert {:error, {:forbidden, :network_admin}} =
               AccountsAdmin.reset(ctx.plain, "estudio", "jefa", false)

      assert {:error, {:forbidden, :network_admin}} =
               AccountsAdmin.reset(ctx.boss, "globex", "ana", false)

      assert {:error, {:not_found, _, _}} =
               AccountsAdmin.reset(ctx.boss, "estudio", "nadie", false)
    end

    test "the agents of the person keep working unless the admin asks to disconnect them", ctx do
      key = mint_key(ctx.plain_user, "estudio")

      assert {:ok, %{agents_revoked: false}} =
               AccountsAdmin.reset(ctx.boss, "estudio", "ana", false)

      assert {:ok, _} = FindActorByApiKey.run(%{token: key})

      assert {:ok, %{agents_revoked: true}} =
               AccountsAdmin.reset(ctx.boss, "estudio", "ana", true)

      assert {:error, _} = FindActorByApiKey.run(%{token: key})
    end
  end
end
