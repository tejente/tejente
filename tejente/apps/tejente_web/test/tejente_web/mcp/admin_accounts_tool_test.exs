defmodule TejenteWeb.Mcp.AdminAccountsToolTest do
  # SPRINT-041: accounts without mail, password reset and agents over MCP, on networks of simulation.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.FindActorByApiKey
  alias Tejente.Accounts.Users.Application.{FindActorBySessionToken, FindUserIdByEmail, LogIn}
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, OAuthFlow}

  @manage ~w(networks.member.manage networks.member.read knowledge.claim.read)

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("adm"))
    other = create_network(unique("adm"))

    boss = AuthHelpers.create_user()
    add_member(network, boss, "root", [], true)
    add_member(other, boss, "root", [], true)

    ana = AuthHelpers.create_user()
    add_member(network, ana, "ana")

    luis = AuthHelpers.create_user()
    add_member(network, luis, "luis")
    add_member(other, luis, "luis")

    tokens = %{
      "admin" => key(boss, network, @manage),
      "admin_other" => key(boss, other, @manage),
      "admin_readonly" => key(boss, network, ~w(networks.member.read knowledge.claim.read)),
      "plain" => key(ana, network, @manage)
    }

    ctx = %{port: port, network: network, other: other, tokens: tokens}
    Map.merge(ctx, %{boss: boss, ana: ana, luis: luis})
  end

  defp key(user, network, permissions \\ ["knowledge.claim.read"]) do
    Plug.Test.conn(:get, "/")
    |> AuthHelpers.with_api_key_of(user, permissions, network)
    |> token()
  end

  defp tool(ctx, who, name, args) do
    network = if who == "admin_other", do: ctx.other, else: ctx.network
    call(ctx.port, ctx.tokens[who], network, name, args)
  end

  defp people(ctx, action, args, who \\ "admin"),
    do: tool(ctx, who, "member", Map.put(args, "action", action))

  defp agents(ctx, action, args, who \\ "admin"),
    do: tool(ctx, who, "agent_key", Map.put(args, "action", action))

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} = result
    {code, message}
  end

  defp email, do: "n-#{System.unique_integer([:positive])}@example.com"

  defp create_args(extra),
    do:
      Map.merge(%{"email" => email(), "actorId" => "nueva", "requestId" => unique("req")}, extra)

  defp reset_args(actor, extra \\ %{}),
    do: Map.merge(%{"actorId" => actor, "confirm" => actor}, extra)

  # every row of every table, as text
  defp stored do
    %{rows: tables} =
      Repo.query!("""
      SELECT format('%I.%I', schemaname, tablename) FROM pg_tables
      WHERE schemaname IN ('accounts', 'networks', 'knowledge', 'public', 'event_bus')
      """)

    for [table] <- tables,
        %{rows: rows} = Repo.query!("SELECT t::text FROM #{table} t"),
        [row] <- rows,
        do: row
  end

  defp with_debug_log(fun) do
    level = Logger.level()
    Logger.configure(level: :debug)

    try do
      with_log([level: :debug], fun)
    after
      Logger.configure(level: level)
    end
  end

  defp enters?(ctx, network, token),
    do: rpc(ctx.port, token, network, "tools/list").status == 200

  defp oauth(ctx, user, network),
    do:
      OAuthFlow.connect(user.email, network)["access_token"]
      |> tap(&assert(enters?(ctx, network, &1)))

  test "AUTH19 create gives the temporary password once and it must be changed", ctx do
    args = create_args(%{"roles" => [], "admin" => false, "kind" => "person"})

    {body, log} = with_debug_log(fn -> ok(people(ctx, "create", args)) end)

    assert %{
             "actorId" => "nueva",
             "outcome" => "created",
             "temporaryPassword" => password,
             "validUntil" => until
           } = body

    assert Enum.sort(Map.keys(body)) == ~w(actorId outcome temporaryPassword validUntil)
    assert {:ok, _, _} = DateTime.from_iso8601(until)
    assert {:password_change_required, _} = LogIn.run(%{email: args["email"], password: password})

    # neither the logs nor anything stored (events included) holds it
    assert log =~ "action=create result=ok"
    refute log =~ password
    refute Enum.any?(stored(), &(&1 =~ password))

    # repeating, with the same requestId or another, never shows it again
    for again <- [args, Map.put(args, "requestId", unique("req"))] do
      result = people(ctx, "create", again)
      assert {"already_created", message} = refused(result)
      assert message =~ "reset_password"
      refute JSON.encode!(result.body) =~ password
    end

    for {who, args} <- [{"list", %{}}, {"get", %{"actorId" => "nueva"}}] do
      refute JSON.encode!(ok(people(ctx, who, args))) =~ password
    end
  end

  test "AUTH19 an e-mail that already has an account joins without a new password", ctx do
    other = AuthHelpers.create_user()
    body = ok(people(ctx, "create", create_args(%{"email" => other.email})))

    assert body == %{"actorId" => "nueva", "outcome" => "joined"}
    assert {:ok, _} = LogIn.run(%{email: other.email, password: other.password})
    assert {:ok, _} = FindActorBySessionToken.run(%{token: other.token})
  end

  test "AUTH19 create refusals name no account and leave none behind", ctx do
    taken = create_args(%{"actorId" => "ana"})
    assert {"actor_taken", _} = refused(people(ctx, "create", taken))

    assert {:error, {:not_found, _, _}} =
             FindUserIdByEmail.run(%{actor: Actor.system(), email: taken["email"]})

    result = people(ctx, "create", create_args(%{"email" => ctx.ana.email}))
    assert {"already_member", message} = refused(result)
    assert message =~ "reset_password"
    refute message =~ ctx.ana.id

    assert {"invalid_email", _} =
             refused(people(ctx, "create", create_args(%{"email" => "a b@c"})))

    assert {"invalid_request_id", _} =
             refused(people(ctx, "create", Map.delete(create_args(%{}), "requestId")))
  end

  test "AUTH20 reset_password closes the sessions and, only if asked, the agents", ctx do
    key = key(ctx.ana, ctx.network)

    {body, log} =
      with_debug_log(fn -> ok(people(ctx, "reset_password", reset_args("ana"))) end)

    assert %{"actorId" => "ana", "agentsRevoked" => false, "temporaryPassword" => password} = body

    assert Enum.sort(Map.keys(body)) ==
             ~w(actorId agentsRevoked temporaryPassword validUntil)

    refute log =~ password
    refute Enum.any?(stored(), &(&1 =~ password))

    assert {:error, :invalid_token} = FindActorBySessionToken.run(%{token: ctx.ana.token})
    assert {:password_change_required, _} = LogIn.run(%{email: ctx.ana.email, password: password})
    assert enters?(ctx, ctx.network, key)

    assert %{"agentsRevoked" => true} =
             ok(people(ctx, "reset_password", reset_args("ana", %{"revokeAgents" => true})))

    refute enters?(ctx, ctx.network, key)
  end

  test "AUTH20 reset_password needs confirm and refuses a person of another network", ctx do
    assert {"confirmation_required", _} =
             refused(people(ctx, "reset_password", %{"actorId" => "ana"}))

    assert {"confirmation_required", _} =
             refused(people(ctx, "reset_password", reset_args("ana", %{"confirm" => "luis"})))

    assert {"user_in_other_networks", _} =
             refused(people(ctx, "reset_password", reset_args("luis")))

    assert {:ok, _} = LogIn.run(%{email: ctx.luis.email, password: ctx.luis.password})
    assert {:ok, _} = FindActorBySessionToken.run(%{token: ctx.ana.token})

    assert {"not_found", message} = refused(people(ctx, "reset_password", reset_args("nadie")))
    assert message == "There is no member nadie."
  end

  test "AUTH20 an instance account cannot be taken over by creating and resetting it", ctx do
    staff = AuthHelpers.create_user(["instance_admin"])

    assert %{"outcome" => "joined"} =
             ok(people(ctx, "create", create_args(%{"email" => staff.email})))

    assert {"instance_account", message} =
             refused(
               people(ctx, "reset_password", reset_args("nueva", %{"revokeAgents" => true}))
             )

    assert message =~ "instance"
    assert {:ok, _} = LogIn.run(%{email: staff.email, password: staff.password})
    assert {:ok, _} = FindActorBySessionToken.run(%{token: staff.token})

    assert {:error, {:forbidden, :instance_account}} =
             TejenteWeb.AccountsAdmin.reset(ctx.boss.actor, ctx.network, "nueva", false)
  end

  test "AUTH20 reset_password over MCP refuses the caller's own account", ctx do
    assert {"own_account", _} = refused(people(ctx, "reset_password", reset_args("root")))
    assert {:ok, _} = LogIn.run(%{email: ctx.boss.email, password: ctx.boss.password})
    assert {:ok, _} = FindActorBySessionToken.run(%{token: ctx.boss.token})
  end

  test "MB9 joining an existing account does not revive what it had in the network", ctx do
    here = key(ctx.luis, ctx.network)
    there = key(ctx.luis, ctx.other)
    OAuthFlow.pilot([ctx.network])
    access = oauth(ctx, ctx.luis, ctx.network)

    # removed without revoking, as removals were before this rule
    :ok =
      Tejente.Networks.Memberships.Application.RemoveMember.run(%{
        actor: ctx.boss.actor,
        network: ctx.network,
        actor_id: "luis"
      })

    assert %{"outcome" => "joined"} =
             ok(people(ctx, "create", create_args(%{"email" => ctx.luis.email})))

    refute enters?(ctx, ctx.network, here)
    refute enters?(ctx, ctx.network, access)
    assert enters?(ctx, ctx.other, there)
  end

  test "AUTH19 repeating a create that joined does not treat the person as without password",
       ctx do
    other = AuthHelpers.create_user()
    args = create_args(%{"email" => other.email})
    assert %{"outcome" => "joined"} = ok(people(ctx, "create", args))

    assert {"already_created", message} = refused(people(ctx, "create", args))
    assert message =~ "their own password"
    assert message =~ "Only if"
    assert message =~ "reset_password"
  end

  test "AG7 agent_key list gives no secrets and only the agents of this network", ctx do
    mine = key(ctx.ana, ctx.network)
    theirs = key(ctx.luis, ctx.other)

    OAuthFlow.pilot([ctx.network])
    access = oauth(ctx, ctx.ana, ctx.network)

    body = ok(agents(ctx, "list", %{"actorId" => "ana"}))
    assert %{"total" => 3, "agents" => rows} = body
    assert Enum.sort(Enum.map(rows, & &1["kind"])) == ~w(connection key key)

    for row <- rows do
      assert Enum.sort(Map.keys(row)) ==
               ~w(actorId createdAt expiresAt id kind lastUsedAt name owner prefix profile)

      assert %{"actorId" => "ana", "owner" => "ana"} = row
    end

    text = JSON.encode!(ok(agents(ctx, "list", %{"limit" => 20})))
    for secret <- [mine, theirs, access], do: refute(text =~ secret)
    [_, _, secret] = String.split(mine, "_", parts: 3)
    refute text =~ secret
    refute text =~ ~r/hash|userId|ownerId|token/i

    ids = fn who ->
      ok(agents(ctx, "list", %{"actorId" => "luis"}, who))["agents"] |> Enum.map(& &1["id"])
    end

    assert ids.("admin") == []
    assert [_] = ids.("admin_other")

    # pages
    assert %{"agents" => [first], "nextCursor" => cursor, "total" => total} =
             ok(agents(ctx, "list", %{"limit" => 1}))

    assert total >= 2

    assert %{"agents" => [second]} = ok(agents(ctx, "list", %{"limit" => 1, "cursor" => cursor}))
    refute first["id"] == second["id"]

    # `mine`, the "plain" key and the connection: only an admin gets the count
    assert ok(people(ctx, "get", %{"actorId" => "ana"}))["member"]["agentCount"] == 3
    directory = ok(people(ctx, "get", %{"actorId" => "ana"}, "plain"))["member"]
    refute Map.has_key?(directory, "agentCount")
  end

  test "AG8 a revoked key or connection does not enter again", ctx do
    key = key(ctx.ana, ctx.network)
    OAuthFlow.pilot([ctx.network])
    access = oauth(ctx, ctx.ana, ctx.network)

    rows = ok(agents(ctx, "list", %{"actorId" => "ana"}))["agents"]

    for row <- rows, row["kind"] == "connection" or row["prefix"] == prefix(key) do
      args = %{"id" => row["id"], "kind" => row["kind"]}
      assert {"confirmation_required", _} = refused(agents(ctx, "revoke", args))

      args = Map.merge(args, %{"confirm" => row["id"], "reason" => "Lost laptop."})

      assert ok(agents(ctx, "revoke", args)) ==
               %{"id" => row["id"], "kind" => row["kind"], "revoked" => true}
    end

    refute enters?(ctx, ctx.network, key)
    refute enters?(ctx, ctx.network, access)
    assert enters?(ctx, ctx.network, ctx.tokens["plain"])
  end

  defp prefix("ak_" <> rest), do: rest |> String.split("_") |> hd()

  test "AG8 an agent of another network, or none, is not_found", ctx do
    theirs = key(ctx.luis, ctx.other)

    [%{"id" => id}] = ok(agents(ctx, "list", %{"actorId" => "luis"}, "admin_other"))["agents"]

    for {id, kind} <- [
          {id, "key"},
          {id, "connection"},
          {Ecto.UUID.generate(), "key"},
          {"not-an-id", "key"},
          {"not-an-id", "connection"}
        ] do
      args = %{"id" => id, "kind" => kind, "confirm" => id}

      assert refused(agents(ctx, "revoke", args)) ==
               {"not_found", "There is no agent #{id}."}
    end

    assert enters?(ctx, ctx.other, theirs)
  end

  test "MB9 remove revokes the agents of the person in this network only", ctx do
    here = key(ctx.luis, ctx.network)
    there = key(ctx.luis, ctx.other)

    OAuthFlow.pilot([ctx.network, ctx.other])
    access_here = oauth(ctx, ctx.luis, ctx.network)
    access_there = oauth(ctx, ctx.luis, ctx.other)
    ana = key(ctx.ana, ctx.network)

    assert %{"removed" => true} =
             ok(people(ctx, "remove", %{"actorId" => "luis", "confirm" => "luis"}))

    for token <- [here, access_here] do
      refute enters?(ctx, ctx.network, token)
    end

    assert {:error, _} = FindActorByApiKey.run(%{token: here})
    assert {:ok, _} = FindActorByApiKey.run(%{token: there})
    assert enters?(ctx, ctx.other, there)
    assert enters?(ctx, ctx.other, access_there)
    assert enters?(ctx, ctx.network, ana)

    assert ok(agents(ctx, "list", %{}))["agents"] |> Enum.all?(& &1["actorId"])
  end

  test "MAN13 whoever is not an admin, or whose key may not manage, is refused", ctx do
    key(ctx.ana, ctx.network)
    [%{"id" => id} | _] = ok(agents(ctx, "list", %{"actorId" => "ana"}))["agents"]

    calls = [
      {"member", "create", create_args(%{})},
      {"member", "reset_password", reset_args("root")},
      {"member", "remove", %{"actorId" => "root", "confirm" => "root"}},
      {"agent_key", "list", %{}},
      {"agent_key", "revoke", %{"id" => id, "kind" => "key", "confirm" => id}}
    ]

    for {name, action, args} <- calls, who <- ~w(plain admin_readonly) do
      {code, message} = refused(tool(ctx, who, name, Map.put(args, "action", action)))
      assert code == "forbidden", "#{who} #{name} #{action}: #{message}"
    end

    assert {:ok, _} = LogIn.run(%{email: ctx.boss.email, password: ctx.boss.password})
  end

  # an instance admin who only belongs to the network does not administer it over MCP
  test "MAN13 the instance permissions of a plain member give nothing here", ctx do
    staff = AuthHelpers.create_user(["instance_admin"])
    add_member(ctx.network, staff, "staff")

    permissions = @manage ++ ["networks.membership.add"]

    token =
      case Tejente.Accounts.ApiKeys.Application.CreateApiKey.run(%{
             id: Ecto.UUID.generate(),
             name: "staff",
             permissions: permissions,
             network: ctx.network,
             actor: staff.actor
           }) do
        {:ok, %{token: token}} -> token
        {:error, _} -> key(staff, ctx.network, @manage)
      end

    ctx = put_in(ctx.tokens["staff"], token)

    for {name, action, args} <- [
          {"member", "create", create_args(%{})},
          {"member", "reset_password", reset_args("ana")},
          {"agent_key", "list", %{}}
        ] do
      assert {"forbidden", _} =
               refused(tool(ctx, "staff", name, Map.put(args, "action", action)))
    end
  end

  test "MAN6 a suspended network lists the agents and changes nothing", ctx do
    key(ctx.ana, ctx.network)

    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Actor.system(),
        id: ctx.network
      })

    [%{"id" => id} | _] = ok(agents(ctx, "list", %{"actorId" => "ana"}))["agents"]

    for {result, _} <- [
          {people(ctx, "create", create_args(%{})), :create},
          {people(ctx, "reset_password", reset_args("ana")), :reset},
          {agents(ctx, "revoke", %{"id" => id, "kind" => "key", "confirm" => id}), :revoke}
        ] do
      assert {"network_suspended", _} = refused(result)
    end
  end
end
