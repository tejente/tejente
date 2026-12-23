defmodule TejenteWeb.PlatformAccountsTest do
  # AUTH21: an account with a platform role is never a member of a network. Real connections: both
  # contexts lock the same account, and two sandboxed repos would wait for each other for ever.
  use ExUnit.Case, async: false

  use TejenteWeb, :verified_routes

  import ExUnit.CaptureLog
  import Plug.Conn, only: [get_session: 2]
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.FindActorByApiKey
  alias Tejente.Accounts.Shared.Infrastructure.Repo, as: AccountsRepo
  alias Tejente.Accounts.Users.Application.{GrantRole, LogIn, RevokeRole}

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    AddMember,
    CreateInvitation,
    ListMyNetworks,
    RemoveMember
  }

  alias Tejente.Networks.Networks.Application.{DeleteNetwork, SuspendNetwork}
  alias Tejente.Networks.Shared.Infrastructure.Repo, as: NetworksRepo
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, OAuthFlow}

  @endpoint TejenteWeb.Endpoint
  @roles ~w(instance_admin admin operator)
  @manage ~w(networks.member.manage networks.member.read knowledge.claim.read)

  setup_all do
    real_connections()
    start_server()
  end

  setup do
    network = create_network(unique("plt"), [])
    boss = AuthHelpers.create_user()
    add_member(network, boss, "jefa", [], true)
    on_exit(fn -> Application.delete_env(:tejente_web, :instance_admin) end)
    %{network: network, boss: boss}
  end

  defp grant(user, role),
    do: GrantRole.run(%{user_id: user.id, role: role, actor: Actor.system()})

  defp join(network, user, actor_id \\ "nueva") do
    AddMember.run(%{
      actor: Actor.system(),
      network: network,
      user_id: user.id,
      actor_id: actor_id,
      kind: :person,
      roles: [],
      admin: false
    })
  end

  defp leave(network, admin) do
    :ok = RemoveMember.run(%{actor: admin.actor, network: network, actor_id: "nueva"})
  end

  defp networks_of(user) do
    {:ok, networks} = ListMyNetworks.run(user.id)
    Enum.map(networks, & &1.id)
  end

  defp roles_of(user) do
    %{rows: [[roles]]} =
      AccountsRepo.query!("SELECT roles FROM accounts.users WHERE id = $1", [
        Ecto.UUID.dump!(user.id)
      ])

    roles
  end

  defp conn_of(user),
    do: Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => user.token})

  defp key(user, network, permissions),
    do: build_conn() |> AuthHelpers.with_api_key_of(user, permissions, network) |> token()

  defp invite(network, actor_id) do
    {:ok, %{token: token}} =
      CreateInvitation.run(%{
        actor: Actor.system(),
        network: network,
        email: "#{actor_id}-#{System.unique_integer([:positive])}@example.com",
        actor_id: actor_id,
        kind: :person,
        roles: [],
        admin: false
      })

    token
  end

  describe "joining" do
    test "AUTH21 AddMember refuses an account with each platform role", %{network: network} do
      for role <- @roles do
        user = AuthHelpers.create_user([role])
        assert {:error, :account_not_eligible} = join(network, user)
        assert networks_of(user) == []
      end
    end

    test "AUTH21 a revoked role lets the account join", %{network: network} do
      user = AuthHelpers.create_user(["operator"])
      assert {:error, :account_not_eligible} = join(network, user)

      :ok = RevokeRole.run(%{user_id: user.id, role: "operator", actor: Actor.system()})

      assert :ok = join(network, user)
    end

    test "AUTH21 adding a current member again answers as before", %{
      network: network,
      boss: boss
    } do
      assert {:error, {:already_exists, _, _}} = join(network, boss, "otra")
    end

    test "AUTH21 /admin/networks tells the instance admin that two accounts are needed", %{
      network: network
    } do
      staff = AuthHelpers.create_user(["instance_admin"])

      for role <- @roles do
        target = AuthHelpers.create_user([role])
        {:ok, view, _} = live(conn_of(staff), "/admin/networks")

        html =
          view
          |> form("#member-form",
            member: %{
              network: network,
              email: target.email,
              actor_id: "nueva",
              kind: "person",
              roles: "",
              admin: "false"
            }
          )
          |> render_submit()

        assert html =~ "No se ha añadido"
        assert html =~ "dos cuentas"
        assert networks_of(target) == []
      end
    end

    test "AUTH21 the account form tells a network admin only that the account cannot be a member",
         %{network: network, boss: boss} do
      for role <- @roles do
        target = AuthHelpers.create_user([role])
        {:ok, view, _} = live(conn_of(boss), "/n/#{network}/members/new-account")

        view
        |> form("#account-form",
          account: %{email: target.email, actor_id: "nueva", roles: "", admin: "false"}
        )
        |> render_submit()

        notice = view |> element(".cj-notice[role=alert]:not(.cj-flash)", "!") |> render()
        assert notice =~ "Esta cuenta no puede ser miembro de la red."
        refute notice =~ ~r/plataforma|instancia|dos cuentas|\brol\b/i
        assert networks_of(target) == []
      end
    end

    test "AUTH21 the account form tells the instance admin that two accounts are needed", %{
      network: network
    } do
      staff = AuthHelpers.create_user(["instance_admin"])
      target = AuthHelpers.create_user(["operator"])
      {:ok, view, _} = live(conn_of(staff), "/admin/networks/#{network}/accounts/new")

      html =
        view
        |> form("#account-form",
          account: %{email: target.email, actor_id: "nueva", roles: "", admin: "false"}
        )
        |> render_submit()

      assert html =~ "dos cuentas"
      assert networks_of(target) == []
    end

    test "AUTH21 member create over MCP refuses without saying that it is a platform account", %{
      port: port,
      network: network,
      boss: boss
    } do
      token = key(boss, network, @manage)

      for role <- @roles do
        target = AuthHelpers.create_user([role])

        assert %{error?: true, body: body} =
                 call(port, token, network, "member", %{
                   "action" => "create",
                   "email" => target.email,
                   "actorId" => "nueva",
                   "requestId" => unique("req")
                 })

        assert body == %{
                 "error" => %{
                   "code" => "account_not_eligible",
                   "message" => "This account cannot be a member of the network."
                 }
               }

        assert networks_of(target) == []
      end
    end

    test "AUTH20 AUTH21 an instance account cannot be taken over by creating and resetting it", %{
      port: port,
      network: network,
      boss: boss
    } do
      staff = AuthHelpers.create_user(["instance_admin"])
      token = key(boss, network, @manage)

      create = %{"email" => staff.email, "actorId" => "nueva", "requestId" => unique("req")}

      assert %{error?: true} =
               call(port, token, network, "member", Map.put(create, "action", "create"))

      reset = %{"action" => "reset_password", "actorId" => "nueva", "confirm" => "nueva"}

      assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
               call(port, token, network, "member", reset)

      assert {:ok, _} = LogIn.run(%{email: staff.email, password: staff.password})
    end

    test "AUTH21 a refused creation revokes no key or connection", %{
      port: port,
      network: network,
      boss: boss
    } do
      former = AuthHelpers.create_user()
      :ok = join(network, former)
      token = key(former, network, ["knowledge.claim.read"])
      OAuthFlow.pilot([network])
      access = OAuthFlow.connect(former.email, network)["access_token"]
      assert rpc(port, access, network, "tools/list").status == 200
      leave(network, boss)
      :ok = grant(former, "operator")

      fields = %{email: former.email, actor_id: "vuelve", kind: :person, roles: [], admin: false}

      assert {:error, :account_not_eligible} =
               TejenteWeb.AccountsAdmin.create(boss.actor, network, fields)

      assert {:ok, _} = FindActorByApiKey.run(%{token: token})

      # the connection was not revoked either: it enters again once the account is a member
      :ok = RevokeRole.run(%{user_id: former.id, role: "operator", actor: Actor.system()})
      :ok = join(network, former, "vuelve")
      assert rpc(port, access, network, "tools/list").status == 200
    end

    test "AUTH21 a platform account that accepts an invitation is told why, and the link stays open",
         %{network: network} do
      token = invite(network, "nuria")
      staff = AuthHelpers.create_user(["instance_admin"])

      conn = post(conn_of(staff), "/invitations/#{token}/accept")
      html = html_response(conn, 200)
      assert html =~ "dos cuentas"
      refute html =~ "accept-form"
      assert get_session(conn, "invitation_token") == token
      assert networks_of(staff) == []

      other = AuthHelpers.create_user()
      conn = post(conn_of(other), "/invitations/#{token}/accept")
      assert redirected_to(conn) == "/n/#{network}"
      assert networks_of(other) == [network]
    end

    test "AUTH21 inviting the address of a platform account says nothing", %{network: network} do
      staff = AuthHelpers.create_user(["instance_admin"])

      assert {:ok, _} =
               CreateInvitation.run(%{
                 actor: Actor.system(),
                 network: network,
                 email: staff.email,
                 actor_id: "staff",
                 kind: :person,
                 roles: [],
                 admin: false
               })
    end
  end

  describe "granting" do
    test "AUTH21 no platform role is granted to a member, suspended networks included", %{
      network: network
    } do
      user = AuthHelpers.create_user()
      :ok = join(network, user)
      id = user.id

      for role <- @roles do
        assert {:error, {:account_in_network, ^id}} = grant(user, role)
      end

      {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: network})

      for role <- @roles do
        assert {:error, {:account_in_network, ^id}} = grant(user, role)
      end

      assert roles_of(user) == []
    end

    test "AUTH21 it is granted once the account left", %{network: network, boss: boss} do
      user = AuthHelpers.create_user()
      :ok = join(network, user)
      leave(network, boss)

      for role <- @roles, do: assert(:ok = grant(user, role))
    end

    test "AUTH21 it is granted once the network was deleted", %{network: network} do
      user = AuthHelpers.create_user()
      :ok = join(network, user)
      {:ok, _} = DeleteNetwork.run(%{actor: Actor.system(), id: network})

      for role <- @roles, do: assert(:ok = grant(user, role))
    end
  end

  describe "operator" do
    setup %{network: network} do
      member = AuthHelpers.create_user()
      :ok = join(network, member)
      %{member: member}
    end

    test "AUTH21 the start goes on when TEJENTE_ADMIN_EMAIL is a member's, without the role", %{
      member: member
    } do
      password = "a password never logged"

      Application.put_env(:tejente_web, :instance_admin,
        email: member.email,
        password: password
      )

      log = capture_log(fn -> assert :ok = TejenteWeb.Boot.ensure_instance_admin!() end)

      assert log =~ "TEJENTE_ADMIN_EMAIL"
      assert log =~ "member of a network"
      refute log =~ password
      assert roles_of(member) == []
      assert {:ok, _} = LogIn.run(%{email: member.email, password: member.password})
    end

    test "AUTH21 make_instance_admin says that a different account is needed", %{member: member} do
      assert {:error, message} = TejenteWeb.Release.make_instance_admin(member.email)
      assert message =~ "member of a network"
      assert message =~ "different account"
      assert roles_of(member) == []
    end
  end

  test "AUTH21 a configuration with default roles stops the start" do
    config = Application.get_env(:tejente_accounts, Tejente.Accounts.Authorization)

    on_exit(fn ->
      Application.put_env(:tejente_accounts, Tejente.Accounts.Authorization, config)
    end)

    Application.put_env(
      :tejente_accounts,
      Tejente.Accounts.Authorization,
      Keyword.put(config, :default_roles, ["operator"])
    )

    assert_raise ArgumentError,
                 ~r/default_roles/,
                 &Tejente.Accounts.Users.Application.Roles.validate!/0
  end

  # The first side runs inside an open transaction, so it holds the lock of the account until the end
  # of the block: the other side has to wait and then see what was committed.
  describe "at the same time" do
    setup do
      %{user: AuthHelpers.create_user()}
    end

    defp race(repo, first, second) do
      {:ok, task} =
        repo.transaction(fn ->
          assert :ok = first.()
          task = Task.async(second)
          assert Task.yield(task, 500) == nil
          task
        end)

      Task.await(task)
    end

    test "AUTH21 a grant in progress makes joining wait and be refused", %{
      network: network,
      user: user
    } do
      assert {:error, :account_not_eligible} =
               race(AccountsRepo, fn -> grant(user, "operator") end, fn -> join(network, user) end)

      assert networks_of(user) == []
      assert roles_of(user) == ["operator"]
    end

    test "AUTH21 a join in progress makes granting wait and be refused", %{
      network: network,
      user: user
    } do
      id = user.id

      assert {:error, {:account_in_network, ^id}} =
               race(NetworksRepo, fn -> join(network, user) end, fn -> grant(user, "operator") end)

      assert networks_of(user) == [network]
      assert roles_of(user) == []
    end

    test "AUTH21 a grant in progress makes accepting an invitation wait and be refused", %{
      network: network,
      user: user
    } do
      token = invite(network, "nuria")

      assert {:error, :account_not_eligible} =
               race(AccountsRepo, fn -> grant(user, "admin") end, fn ->
                 AcceptInvitation.run(%{user_id: user.id, token: token})
               end)

      assert networks_of(user) == []
    end

    test "AUTH21 an accept in progress makes granting wait and be refused", %{
      network: network,
      user: user
    } do
      token = invite(network, "nuria")

      accept = fn ->
        with {:ok, _} <- AcceptInvitation.run(%{user_id: user.id, token: token}), do: :ok
      end

      assert {:error, {:account_in_network, _}} =
               race(NetworksRepo, accept, fn -> grant(user, "admin") end)

      assert roles_of(user) == []
    end
  end
end
