defmodule TejenteWeb.Mcp.AdminAcceptanceTest do
  # SPRINT-042: the eight points of the acceptance of the work "administration of the network from MCP", on
  # networks of simulation and without using the web to administer; and the admin log of every action.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.Users.Application.LogIn
  alias Tejente.Networks.Memberships.Application.ExpireRoles
  alias TejenteWeb.Test.{AuthHelpers, OAuthFlow}

  defmodule ControlledClock do
    @moduledoc false
    @behaviour Tejente.Shared.Clock
    @key {__MODULE__, :now}

    @impl true
    def utc_now, do: :persistent_term.get(@key)

    def set(%DateTime{microsecond: {usec, _}} = now),
      do: :persistent_term.put(@key, %{now | microsecond: {usec, 6}})

    def clear, do: :persistent_term.erase(@key)
  end

  @admin ~w(networks.member.manage networks.member.read networks.role.read networks.role.write
            knowledge.area.read knowledge.claim.read)

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{"id" => "finance", "owner" => "role:partner", "policy" => %{"level" => "open"}}
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    original = Application.get_env(:tejente_networks, Tejente.Networks.Networks)
    now = DateTime.utc_now()
    ControlledClock.set(now)

    Application.put_env(
      :tejente_networks,
      Tejente.Networks.Networks,
      Keyword.put(original, :clock, ControlledClock)
    )

    on_exit(fn ->
      ControlledClock.clear()
      Application.put_env(:tejente_networks, Tejente.Networks.Networks, original)
    end)

    network = create_network(unique("sim"), @areas)
    other = create_network(unique("sim"), @areas)
    OAuthFlow.pilot([network])

    boss = AuthHelpers.create_user()
    add_member(network, boss, "root", [], true)
    add_member(other, boss, "root", [], true)
    ana = AuthHelpers.create_user()
    add_member(network, ana, "ana")
    luis = AuthHelpers.create_user()
    add_member(network, luis, "luis")

    tokens = %{
      "admin" => key(boss, network, @admin),
      "admin_other" => key(boss, other, @admin),
      "ana" => key(ana, network, @admin),
      "luis" => key(luis, network, ~w(knowledge.claim.read knowledge.area.read))
    }

    call = fn who, name, args ->
      net = if who == "admin_other", do: other, else: network
      call(port, tokens[who], net, name, args)
    end

    {:ok,
     call: call,
     network: network,
     other: other,
     tokens: tokens,
     now: now,
     boss: boss,
     ana: ana,
     luis: luis}
  end

  defp key(user, network, permissions) do
    Plug.Test.conn(:get, "/")
    |> AuthHelpers.with_api_key_of(user, permissions, network)
    |> token()
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => %{"code" => code}}} = result
    code
  end

  defp tool(ctx, who, name, action, args \\ %{}),
    do: ctx.call.(who, name, Map.put(args, "action", action))

  defp people(ctx, action, args \\ %{}), do: ok(tool(ctx, "admin", "member", action, args))

  defp role(ctx, action, args),
    do: ok(tool(ctx, "admin", "role", action, Map.put(args, "requestId", unique("req"))))

  defp log(ctx, args, who \\ "admin") do
    TejenteWeb.Test.drain_all()
    ok(tool(ctx, who, "admin_log", "list", args))
  end

  # the whole log, oldest first
  defp all_entries(ctx, cursor \\ nil) do
    page = log(ctx, if(cursor, do: %{"cursor" => cursor}, else: %{}))

    older =
      case page["nextCursor"] do
        nil -> []
        next -> all_entries(ctx, next)
      end

    older ++ Enum.reverse(page["entries"])
  end

  # the entries `fun` adds, oldest first, as {event, by, on}
  defp added(ctx, fun) do
    before = Enum.map(all_entries(ctx), & &1["id"])
    fun.()

    for e <- all_entries(ctx), e["id"] not in before, do: {e["event"], e["by"], e["on"]}
  end

  defp level(ctx, actor, area) do
    %{"areas" => [%{"level" => level} | _]} =
      ok(tool(ctx, "admin", "role", "effective", %{"actorId" => actor, "area" => area}))

    level
  end

  test "ADM6 the work of administration by MCP, end to end", ctx do
    secrets =
      step_1_invite_and_create(ctx) ++
        step_4_agents(ctx)

    step_2_list_get_update(ctx)
    step_3_roles_with_expiry(ctx)
    secrets = secrets ++ step_5_reset_and_remove(ctx)
    step_6_the_log(ctx, secrets)
    step_7_not_an_admin(ctx)
    step_8_no_retired_tools(ctx)
  end

  # 1. invite with a role; create a person without e-mail, who must change the password
  defp step_1_invite_and_create(ctx) do
    email = "nueva-#{System.unique_integer([:positive])}@example.com"

    assert [{"invitation.sent", "root", "eva"}] =
             added(ctx, fn ->
               invite = %{"email" => "eva@example.com", "actorId" => "eva"}
               send(self(), {:invited, people(ctx, "invite", invite)})
             end)

    assert_received {:invited, %{"link" => link, "invitation" => %{"id" => invitation}}}

    assert [{"invitation.resent", "root", "eva"}, {"invitation.revoked", "root", "eva"}] =
             added(ctx, fn ->
               people(ctx, "resend_invitation", %{"invitationId" => invitation})
               people(ctx, "revoke_invitation", %{"invitationId" => invitation})
             end)

    # refused and repeated actions add nothing
    assert [] =
             added(ctx, fn ->
               assert "not_pending" ==
                        refused(
                          tool(ctx, "admin", "member", "revoke_invitation", %{
                            "invitationId" => invitation
                          })
                        )
             end)

    args = %{"email" => email, "actorId" => "nueva", "requestId" => unique("req")}

    assert [{"member.added", "root", "nueva"}] =
             added(ctx, fn -> send(self(), {:created, people(ctx, "create", args)}) end)

    assert_received {:created, %{"temporaryPassword" => password}}
    assert {:password_change_required, _} = LogIn.run(%{email: email, password: password})

    assert [] =
             added(ctx, fn ->
               assert "already_created" == refused(tool(ctx, "admin", "member", "create", args))
             end)

    [password, link, Path.basename(link), email, "eva@example.com"]
  end

  # 2. list and get show name, roles and whether admin; update changes them
  defp step_2_list_get_update(ctx) do
    role(ctx, "create", %{"name" => "Lector"})

    assert [{"member.updated", "root", "luis"}] =
             added(ctx, fn ->
               people(ctx, "update", %{
                 "actorId" => "luis",
                 "name" => "Luis P",
                 "roles" => ["role:lector"],
                 "reason" => "joins the team"
               })
             end)

    assert %{"name" => "Luis P", "roles" => ["role:lector"], "admin" => false} =
             people(ctx, "get", %{"actorId" => "luis"})["member"]

    assert Enum.any?(people(ctx, "list")["members"], &(&1["actorId"] == "luis"))

    assert [{"settings.changed", "root", nil}] =
             added(ctx, fn -> people(ctx, "settings", %{"showMemberEmails" => true}) end)

    assert [] = added(ctx, fn -> people(ctx, "settings", %{"showMemberEmails" => true}) end)
    assert [] = added(ctx, fn -> people(ctx, "settings") end)
  end

  # 3. a role from a template, its matrix, the preview, an assignment with an end that stops applying
  defp step_3_roles_with_expiry(ctx) do
    %{"id" => role_id} = role(ctx, "create", %{"name" => "Auditor", "template" => "reader"})

    role(ctx, "update", %{
      "id" => role_id,
      "set" => [%{"area" => "finance", "level" => "write"}]
    })

    assert %{"gains" => _, "losses" => _} =
             ok(
               tool(ctx, "admin", "role", "preview", %{
                 "change" => "grant_role",
                 "actorId" => "ana",
                 "roles" => [role_id]
               })
             )

    until = DateTime.add(ctx.now, 86_400)
    before = level(ctx, "ana", "finance")

    assign = %{
      "actorId" => "ana",
      "roles" => [role_id],
      "until" => DateTime.to_iso8601(until),
      "reason" => "closing the year",
      "requestId" => unique("req")
    }

    assert [{"role.assigned", "root", "ana"}] =
             added(ctx, fn -> ok(tool(ctx, "admin", "role", "assign", assign)) end)

    assert [] = added(ctx, fn -> ok(tool(ctx, "admin", "role", "assign", assign)) end)
    assert level(ctx, "ana", "finance") == "write"

    unassign = %{"actorId" => "luis", "roles" => ["role:lector"]}

    assert [{"role.unassigned", "root", "luis"}] =
             added(ctx, fn -> role(ctx, "unassign", unassign) end)

    assert [] = added(ctx, fn -> role(ctx, "unassign", unassign) end)

    ControlledClock.set(DateTime.add(until, 60))
    assert level(ctx, "ana", "finance") == before

    assert [{"role.expired", "system", "ana"}] =
             added(ctx, fn -> {:ok, [_]} = ExpireRoles.run(%{network: ctx.network}) end)
  end

  # 4. keys and OAuth connections without secrets; a revoked one stops entering; no key for somebody else
  defp step_4_agents(ctx) do
    luis_key = ctx.tokens["luis"]
    oauth = OAuthFlow.connect(ctx.luis.email, ctx.network)["access_token"]
    listed = ok(tool(ctx, "admin", "agent_key", "list", %{"actorId" => "luis"}))
    assert ["connection", "key"] = listed["agents"] |> Enum.map(& &1["kind"]) |> Enum.sort()
    refute inspect(listed) =~ luis_key
    refute inspect(listed) =~ oauth

    for %{"id" => id, "kind" => kind} <- listed["agents"] do
      args = %{"id" => id, "kind" => kind, "confirm" => id, "reason" => "lost laptop"}

      assert [{"agent.revoked", "root", "luis"}] =
               added(ctx, fn -> ok(tool(ctx, "admin", "agent_key", "revoke", args)) end)

      assert [] = added(ctx, fn -> ok(tool(ctx, "admin", "agent_key", "revoke", args)) end)
    end

    for token <- [luis_key, oauth],
        do: assert(rpc(ctx.port, token, ctx.network, "tools/list").status == 401)

    assert "invalid_input" == refused(tool(ctx, "admin", "agent_key", "create"))
    [luis_key, oauth]
  end

  # 5. reset a password; remove a person, who loses access
  defp step_5_reset_and_remove(ctx) do
    args = %{"actorId" => "ana", "confirm" => "ana"}

    assert [{"password.reset", "root", "ana"}] =
             added(ctx, fn ->
               send(self(), {:reset, people(ctx, "reset_password", args)})
             end)

    assert_received {:reset, %{"temporaryPassword" => password}}

    remove = %{"actorId" => "ana", "confirm" => "ana", "reason" => "left the studio"}

    # ana has one key: the removal and, with it, its revocation
    assert [{first, "root", "ana"}, {second, "root", "ana"}] =
             added(ctx, fn -> people(ctx, "remove", remove) end)

    assert Enum.sort([first, second]) == ["agent.revoked", "member.removed"]
    assert rpc(ctx.port, ctx.tokens["ana"], ctx.network, "tools/list").status == 401

    assert [] =
             added(ctx, fn ->
               assert "not_found" == refused(tool(ctx, "admin", "member", "remove", remove))
             end)

    [password]
  end

  # 6. everything is there with who, when and on whom, without secrets, and can be queried
  defp step_6_the_log(ctx, secrets) do
    entries = all_entries(ctx)

    for e <- entries do
      assert %{"at" => at, "by" => by, "event" => event} = e
      assert {:ok, _, _} = DateTime.from_iso8601(at)
      assert is_binary(by) and is_binary(event)
      assert Enum.all?(Map.keys(e), &(&1 in ~w(id at by event on reason detail)))
    end

    text = JSON.encode!(entries)

    for secret <- secrets ++ Map.values(ctx.tokens) ++ [ctx.luis.email, ctx.luis.id],
        do: refute(text =~ secret)

    assert [%{"reason" => "left the studio"}] =
             log(ctx, %{"event" => "member.removed"})["entries"]

    assert Enum.all?(
             log(ctx, %{"actorId" => "ana"})["entries"],
             &("ana" in [&1["by"], &1["on"]])
           )

    assert [_, _] = log(ctx, %{"limit" => 2})["entries"]

    later = DateTime.to_iso8601(DateTime.add(ctx.now, 30 * 86_400))
    assert [] = log(ctx, %{"from" => later})["entries"]

    assert Enum.map(log(ctx, %{"until" => later, "limit" => 1})["entries"], & &1["id"]) ==
             Enum.map(log(ctx, %{"limit" => 1})["entries"], & &1["id"])

    assert "invalid_limit" == refused(tool(ctx, "admin", "admin_log", "list", %{"limit" => 101}))

    assert "invalid_input" ==
             refused(tool(ctx, "admin", "admin_log", "list", %{"event" => "x"}))

    assert "invalid_cursor" ==
             refused(tool(ctx, "admin", "admin_log", "list", %{"cursor" => "999999999"}))

    # nothing writes or deletes it, and another network has its own
    assert "invalid_input" == refused(tool(ctx, "admin", "admin_log", "delete"))

    assert Enum.all?(log(ctx, %{}, "admin_other")["entries"], fn e ->
             e["event"] == "member.added" and e["on"] == "root"
           end)
  end

  # 7. who is not an admin reads the directory and nothing else; the last admin stays
  defp step_7_not_an_admin(ctx) do
    user = AuthHelpers.create_user()
    add_member(ctx.network, user, "plain")
    token = key(user, ctx.network, @admin)
    as = fn name, args -> call(ctx.port, token, ctx.network, name, args) end

    directory = ok(as.("member", %{"action" => "list"}))
    assert Map.keys(directory) == ["members"]
    refute inspect(directory) =~ "admin"
    ok(as.("member", %{"action" => "get", "actorId" => "root"}))

    for {name, args} <- [
          {"admin_log", %{"action" => "list"}},
          {"agent_key", %{"action" => "list"}},
          {"member", %{"action" => "invite", "email" => "z@example.com", "actorId" => "zeta"}},
          {"member", %{"action" => "remove", "actorId" => "root", "confirm" => "root"}},
          {"member", %{"action" => "settings"}},
          {"role",
           %{
             "action" => "assign",
             "actorId" => "plain",
             "roles" => ["role:lector"],
             "requestId" => unique("req")
           }}
        ] do
      assert "forbidden" == refused(as.(name, args)), name
    end

    assert "last_admin" ==
             refused(
               tool(ctx, "admin", "member", "update", %{"actorId" => "root", "admin" => false})
             )
  end

  # 8. the retired tools are gone and no description names them (skills and texts: MAN1)
  defp step_8_no_retired_tools(ctx) do
    %{message: %{"result" => %{"tools" => tools}}} =
      rpc(ctx.port, ctx.tokens["admin"], ctx.network, "tools/list")

    assert "admin_log" in Enum.map(tools, & &1["name"])
    refute JSON.encode!(tools) =~ ~r/manage_members|list_members/
    refute JSON.encode!(ok(ctx.call.("admin", "help", %{}))) =~ ~r/manage_members|list_members/
  end
end
