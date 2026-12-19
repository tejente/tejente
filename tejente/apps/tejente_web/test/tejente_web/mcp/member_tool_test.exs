defmodule TejenteWeb.Mcp.MemberToolTest do
  # SPRINT-040: the `member` tool (directory and administration of people) and `role assign/unassign`, on
  # networks of simulation created by the test.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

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

  @manage ~w(networks.member.manage networks.member.read knowledge.claim.read)
  @read ~w(networks.member.read knowledge.claim.read)
  @cards ~w(networks.role.read networks.role.write)
  @now ~U[2026-12-18 10:00:00Z]

  @directory_keys ~w(actorId agentRefs agents kind name roles)
  @secret ~r/userId|user_id|tokenHash|token_hash|passwordHash|"token"|"hash"/

  @admin_only [
    {"invite", %{"email" => "n@example.com", "actorId" => "nueva"}},
    {"update", %{"actorId" => "luis", "name" => "Lu"}},
    {"remove", %{"actorId" => "luis", "confirm" => "luis"}},
    {"resend_invitation", %{"invitationId" => "invitation_x"}},
    {"revoke_invitation", %{"invitationId" => "invitation_x"}},
    {"settings", %{}},
    {"settings", %{"showMemberEmails" => true}}
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    original = Application.get_env(:tejente_networks, Tejente.Networks.Networks)
    ControlledClock.set(@now)

    Application.put_env(
      :tejente_networks,
      Tejente.Networks.Networks,
      Keyword.put(original, :clock, ControlledClock)
    )

    on_exit(fn ->
      ControlledClock.clear()
      Application.put_env(:tejente_networks, Tejente.Networks.Networks, original)
    end)

    network = create_network(unique("mem"), areas())
    seed_roles(network, ["role:reader"])

    tokens = %{
      "admin" => member(network, "root", :person, ["role:owner"], @manage, true),
      "admin_readonly" => member(network, "rita", :person, [], @read, true),
      "ana" => member(network, "ana", :person, ["role:manager"], @read),
      "capable" => member(network, "carl", :person, [], @manage, false),
      "roles_only" => member(network, "rosa", :person, [], @cards, true),
      "luis" => member(network, "luis", :person, [], ["knowledge.claim.read"])
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, network: network, tokens: tokens}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} = result
    {code, message}
  end

  defp member_call(call, who, action, args \\ %{}),
    do: call.(who, "member", Map.put(args, "action", action))

  defp listed(call, who),
    do: Map.new(ok(member_call(call, who, "list"))["members"], &{&1["actorId"], &1})

  defp got(call, who, actor),
    do: ok(member_call(call, who, "get", %{"actorId" => actor}))["member"]

  defp assign(call, actor, role, extra \\ %{}),
    do:
      call.(
        "admin",
        "role",
        Map.merge(%{"action" => "assign", "actorId" => actor, "roles" => [role]}, extra)
      )

  defp unassign(call, actor, role, extra),
    do:
      call.(
        "admin",
        "role",
        Map.merge(%{"action" => "unassign", "actorId" => actor, "roles" => [role]}, extra)
      )

  test "MB6 whoever is not an admin gets only the directory fields from list and get", %{
    call: call
  } do
    # a member, a member whose key could manage, and an admin whose key may not
    for who <- ~w(ana capable admin_readonly) do
      body = ok(member_call(call, who, "list"))
      assert Map.keys(body) == ["members"]

      for member <- body["members"], do: assert(Enum.sort(Map.keys(member)) == @directory_keys)

      assert Enum.sort(Map.keys(got(call, who, "root"))) == @directory_keys

      assert %{"name" => "ana", "kind" => "person", "roles" => ["role:manager"]} =
               got(call, who, "ana")
    end

    assert {"not_found", _} =
             refused(member_call(call, "ana", "get", %{"actorId" => "nobody"}))

    {code, message} = refused(member_call(call, "luis", "list"))
    assert code == "forbidden"
    assert message =~ "networks.member.read"
    assert {"forbidden", _} = refused(member_call(call, "luis", "get", %{"actorId" => "root"}))
  end

  test "MB7 the directory shows e-mails only when the network does", %{call: call} do
    refute Enum.any?(Map.values(listed(call, "ana")), &Map.has_key?(&1, "email"))
    ok(member_call(call, "admin", "settings", %{"showMemberEmails" => true}))
    assert Enum.all?(Map.values(listed(call, "ana")), &(&1["email"] =~ "@"))
    assert got(call, "ana", "root")["email"] =~ "@"
  end

  test "MAN2 whoever is not an admin, or whose key may not manage, is refused every other action",
       %{call: call} do
    for {action, args} <- @admin_only do
      for who <- ~w(ana admin_readonly) do
        {code, message} = refused(member_call(call, who, action, args))
        assert code == "forbidden", "#{who} #{action}: #{message}"
        assert message =~ "networks.member.manage"
      end

      {code, message} = refused(member_call(call, "capable", action, args))
      assert code == "forbidden", "capable #{action}: #{message}"
      assert message =~ "not an admin"
    end

    for action <- ~w(assign unassign) do
      args = %{"action" => action, "actorId" => "luis", "roles" => ["role:reader"]}
      # a key that neither reads the role cards nor manages members does not see the tool
      assert %{error?: true} = call.("ana", "role", args)
      assert {"forbidden", message} = refused(call.("capable", "role", args))
      assert message =~ "not an admin"
    end

    assert listed(call, "ana")["luis"]["roles"] == []
  end

  test "MAN4 an admin also sees e-mails, the flag, joining, invitations, settings, the catalog and the history",
       %{call: call} do
    ok(
      member_call(call, "admin", "invite", %{
        "email" => "nueva@example.com",
        "actorId" => "nueva"
      })
    )

    ok(assign(call, "ana", "role:reader", %{"until" => "2027-03-31T00:00:00Z"}))

    body = ok(member_call(call, "admin", "list"))

    assert Enum.sort(Map.keys(body)) == ~w(catalog history invitations members settings)
    assert body["settings"] == %{"showMemberEmails" => false, "emailDocumentNotices" => false}
    assert [%{"actorId" => "nueva", "state" => "pending"}] = body["invitations"]
    assert Enum.any?(body["catalog"], &(&1["id"] == "role:reader"))
    assert Enum.any?(body["history"], &(&1["actorId"] == "ana" and &1["action"] == "granted"))

    for member <- body["members"] do
      assert Enum.sort(Map.keys(member)) ==
               Enum.sort(@directory_keys ++ ~w(admin email joinedAt))

      assert member["email"] =~ "@"
      assert {:ok, _, _} = DateTime.from_iso8601(member["joinedAt"])
    end

    one = got(call, "admin", "ana")

    assert Enum.sort(Map.keys(one)) ==
             Enum.sort(@directory_keys ++ ~w(admin agentCount email joinedAt roleExpiry))

    assert Enum.sort_by(one["roleExpiry"], & &1["role"]) == [
             %{"role" => "role:manager", "until" => nil},
             %{"role" => "role:reader", "until" => "2027-03-31T00:00:00Z"}
           ]

    refute JSON.encode!(body) =~ @secret
    refute JSON.encode!(one) =~ @secret
    assert {"not_found", _} = refused(member_call(call, "admin", "get", %{"actorId" => "no"}))
  end

  test "RP18 role assign with until stops applying when it is reached", %{call: call} do
    until = DateTime.add(@now, 3600)

    assert %{"actorId" => "luis", "roles" => ["role:reader"]} =
             ok(
               assign(call, "luis", "role:reader", %{
                 "until" => DateTime.to_iso8601(until),
                 "requestId" => "req-assign-1"
               })
             )

    assert got(call, "ana", "luis")["roles"] == ["role:reader"]

    ControlledClock.set(DateTime.add(until, 1))
    assert got(call, "ana", "luis")["roles"] == []
    assert got(call, "admin", "luis")["roleExpiry"] == []
  end

  test "RP18 giving roles needs the member permission: reading and writing the cards is not enough",
       %{
         call: call
       } do
    for action <- ~w(assign unassign) do
      args = %{"action" => action, "actorId" => "luis", "roles" => ["role:reader"]}
      {code, message} = refused(call.("roles_only", "role", args))
      assert code == "forbidden"
      assert message =~ "networks.member.manage"
    end

    assert listed(call, "ana")["luis"]["roles"] == []
  end

  test "RP7 a key that only manages members sees role, and may not read or write the cards", %{
    call: call,
    network: network,
    tokens: tokens,
    port: port
  } do
    %{message: %{"result" => %{"tools" => tools}}} =
      rpc(port, tokens["admin"], network, "tools/list")

    assert %{"annotations" => %{"destructiveHint" => true}} =
             Enum.find(tools, &(&1["name"] == "role"))

    for {args, permission} <- [
          {%{"action" => "list"}, "networks.role.read"},
          {%{"action" => "create", "name" => "Other", "requestId" => "req-c"},
           "networks.role.write"}
        ] do
      {code, message} = refused(call.("admin", "role", args))
      assert code == "forbidden"
      assert message =~ permission
    end
  end

  test "RP18 unassign takes no until", %{call: call} do
    ok(assign(call, "luis", "role:reader"))

    {code, message} =
      refused(unassign(call, "luis", "role:reader", %{"until" => "2027-03-31T00:00:00Z"}))

    assert code == "invalid_input"
    assert message =~ "until"
    assert got(call, "ana", "luis")["roles"] == ["role:reader"]
  end

  test "RP18 unassign takes a role away and keeps the others", %{call: call} do
    assert %{"roles" => ["role:manager", "role:reader"]} =
             ok(assign(call, "ana", "role:reader"))

    assert %{"roles" => ["role:reader"]} =
             ok(unassign(call, "ana", "role:manager", %{"reason" => "Moved"}))
  end

  test "RP19 role assign never leaves the network without an admin", %{call: call} do
    {code, message} =
      refused(
        assign(call, "root", "role:reader", %{"until" => "2027-03-31T00:00:00Z", "roles" => []})
      )

    assert code == "invalid_roles", message

    {code, _} = refused(assign(call, "root", "role:admin"))
    assert code == "invalid_reason"

    # the only holder of role:admin cannot hold it with an end date
    {code, _} =
      refused(
        assign(call, "root", "role:admin", %{
          "until" => "2027-03-31T00:00:00Z",
          "reason" => "For a while"
        })
      )

    assert code == "last_admin"

    ok(assign(call, "root", "role:admin", %{"reason" => "Owner"}))
    {code, _} = refused(unassign(call, "root", "role:admin", %{"reason" => "Leaving"}))
    assert code == "last_admin"
    assert "role:admin" in got(call, "admin", "root")["roles"]
  end

  test "MAN1 the server no longer has the retired tools and nothing names them", %{
    network: network,
    tokens: tokens,
    port: port,
    call: call
  } do
    retired = ~r/manage_members|list_members/

    %{message: %{"result" => %{"tools" => tools}}} =
      rpc(port, tokens["admin"], network, "tools/list")

    names = Enum.map(tools, & &1["name"])
    assert "member" in names
    refute Enum.any?(names, &(&1 =~ retired))
    refute JSON.encode!(tools) =~ retired

    # the help of every tool
    for name <- names do
      refute JSON.encode!(call.("admin", "help", %{"tool" => name}).body) =~ retired, name
    end

    refute JSON.encode!(ok(call.("admin", "help", %{}))) =~ retired

    # hints, errors and translations are source text: none of it may name them
    apps = Path.expand("../../../..", __DIR__)

    files =
      Path.wildcard(Path.join(apps, "*/lib/**/*.{ex,heex}")) ++
        Path.wildcard(Path.join(apps, "*/priv/gettext/**/*.{po,pot}")) ++ current_docs(apps)

    assert length(files) > 100
    assert for(file <- files, File.read!(file) =~ retired, do: file) == []
  end

  # The docs that describe the system as it is. History (ADRs, plans, sprints, migration notes) keeps the
  # names of its time.
  defp current_docs(apps) do
    for doc <- ~w(docs/SPEC.md docs/CONTEXT_MAP.md docs/GLOSSARY.md README.md CLAUDE.md AGENTS.md),
        do: Path.expand(Path.join("..", doc), apps)
  end
end
