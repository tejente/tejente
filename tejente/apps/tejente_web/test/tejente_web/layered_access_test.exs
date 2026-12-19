defmodule TejenteWeb.LayeredAccessTest do
  # RP13-RP17 through MCP, on networks of simulation made by the test.
  #
  # Equivalence with SPRINT-028. Every access test that existed passes as it was, except the ones listed here,
  # which are the cases this sprint restricts (or, for inheritance, the one it prescribes):
  #
  #  1. a cell of a sub-area above the role's level in the parent is refused when written, and counts as the
  #     parent's when it is already stored (`MatrixAccessTest` RP6 no longer gives `decide` only in the child);
  #  2. a sub-area without a cell inherits the cells of its parent, unless it closes itself
  #     (`RoleMatrixTest` RP2, RP4 and RP6 now list the sub-area);
  #  3. a visibility set on a parent (`invisible`, `discoverable`) applies to its sub-areas, and an `open` set
  #     on a sub-area of a parent that is not open no longer counts;
  #  4. who comes into an area only through a cell lower than `propose` (or `write`) no longer proposes (or
  #     publishes directly);
  #  5. a key without any capability that writes reads and no more.
  #
  # Who the area configuration lets in (owner, audience, `open`) reads, proposes and writes as before.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias TejenteWeb.ApiKeyProfiles
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.AuthHelpers

  @admin ~w(knowledge.work.write knowledge.area.read knowledge.claim.read knowledge.claim.propose networks.role.read
            networks.role.write networks.member.manage)

  @areas [
    %{
      "id" => "comercial",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "public"}
    },
    %{"id" => "nominas", "parent" => "comercial", "owner" => "role:partner"},
    %{
      "id" => "legal",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:lawyer"}
    },
    %{"id" => "contracts", "parent" => "legal", "owner" => "role:partner"},
    %{
      "id" => "quality",
      "owner" => "role:partner",
      "policy" => %{"level" => "reviewed", "defaultVisibility" => "role:lawyer"}
    }
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("layers"), @areas)
    admin = member(network, "root", :person, [], @admin, true)

    tokens = %{
      "admin" => admin,
      "pat" => member(network, "pat", :person, ["role:partner"]),
      "luis" => member(network, "luis", :person, [], ApiKeyProfiles.permissions("write", true))
    }

    call = fn who, name, args ->
      call(port, Map.get(tokens, who, who), network, name, args)
    end

    {:ok, call: call, network: network}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} = result
    {code, message}
  end

  defp role(call, args), do: call.("admin", "role", Map.put(args, "requestId", unique("req")))

  defp update(call, id, args),
    do: role(call, Map.merge(%{"action" => "update", "id" => id}, args))

  defp new_role(call, name, matrix),
    do: ok(role(call, %{"action" => "create", "name" => name, "matrix" => matrix}))["id"]

  defp give(call, actor, role),
    do:
      ok(
        call.("admin", "role", %{
          "action" => "assign",
          "actorId" => actor,
          "roles" => [role]
        })
      )

  defp seen(call, who),
    do:
      call.(who, "list_areas", %{})
      |> ok()
      |> Map.fetch!("areas")
      |> Enum.map(& &1["id"])
      |> Enum.sort()

  defp propose(call, who, area),
    do:
      call.(who, "propose", %{
        "requestId" => unique("req"),
        "type" => "new",
        "area" => area,
        "text" => "Note #{unique("t")} about the #{area} process of this week",
        "source" => %{"location" => "meeting #{unique("m")}"}
      })

  defp status(call, who, area), do: ok(propose(call, who, area))["status"]

  # a key of a new member `actor`, `full` (AK1) or with `permissions`
  defp full_key(network, actor, admin \\ false) do
    user = AuthHelpers.create_user(["admin"])
    :ok = add_member(network, user, actor, [], admin)

    {:ok, %{token: token}} =
      CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: "full agent",
        full: true,
        network: network,
        actor: user.actor
      })

    token
  end

  test "RP14 role update refuses a cell or a visibility more open than the parent, naming it", %{
    call: call
  } do
    ok(
      update(call, "role:reader", %{"set" => [%{"area" => "legal", "visibility" => "invisible"}]})
    )

    id = new_role(call, "Auditor", [%{"area" => "legal", "level" => "read"}])

    {code, message} =
      refused(update(call, id, %{"set" => [%{"area" => "contracts", "level" => "decide"}]}))

    assert code == "invalid_matrix"
    assert message =~ "contracts" and message =~ "legal" and message =~ "read"

    {code, message} =
      refused(update(call, id, %{"set" => [%{"area" => "contracts", "visibility" => "open"}]}))

    assert code == "invalid_matrix"
    assert message =~ "legal" and message =~ "invisible"

    # raising the parent and the sub-area together is accepted
    ok(
      update(call, id, %{
        "set" => [
          %{"area" => "legal", "level" => "write"},
          %{"area" => "contracts", "level" => "write"}
        ]
      })
    )
  end

  test "RP14 restricting the parent lowers what its sub-areas had", %{call: call} do
    id =
      new_role(call, "Auditor", [
        %{"area" => "legal", "level" => "decide"},
        %{"area" => "contracts", "level" => "decide"}
      ])

    ok(update(call, id, %{"set" => [%{"area" => "legal", "level" => "read"}]}))

    card = ok(call.("admin", "role", %{"action" => "get", "id" => id}))
    levels = Map.new(card["matrix"], &{&1["area"], &1["level"]})
    assert %{"legal" => "read", "contracts" => "read"} = levels
  end

  test "RP15 read does not propose, propose does not publish, and the stricter policy wins", %{
    call: call
  } do
    id = new_role(call, "Auditor", [%{"area" => "legal", "level" => "read"}])
    give(call, "luis", id)

    assert "legal" in seen(call, "luis")
    rejected = ok(propose(call, "luis", "legal"))
    assert %{"status" => "rejected", "violations" => [%{"code" => "forbidden"}]} = rejected

    # the sub-area inherits the level: nothing there either
    assert status(call, "luis", "contracts") == "rejected"

    work = fn ->
      call.("luis", "work", %{
        "action" => "create",
        "requestId" => unique("req"),
        "area" => "legal",
        "title" => "Review the standard clause"
      })
    end

    # what is written directly, with no review, takes `write`
    assert {"forbidden", _} = refused(work.())

    ok(update(call, id, %{"set" => [%{"area" => "legal", "level" => "propose"}]}))
    assert {"forbidden", _} = refused(work.())
    # an open area publishes only with `write`
    assert status(call, "luis", "legal") == "queued"

    ok(update(call, id, %{"set" => [%{"area" => "legal", "level" => "write"}]}))
    assert status(call, "luis", "legal") == "published"
    ok(work.())

    # a reviewed area queues whoever writes
    ok(update(call, id, %{"set" => [%{"area" => "quality", "level" => "write"}]}))
    assert status(call, "luis", "quality") == "queued"
  end

  test "RP16 a full key of a person without access neither sees nor writes the area", %{
    call: call,
    network: network
  } do
    token = full_key(network, "eva")

    refute "legal" in seen(call, token)
    refute "contracts" in seen(call, token)

    assert %{"status" => "rejected", "violations" => [%{"code" => "area_not_found"}]} =
             ok(propose(call, token, "legal"))
  end

  test "RP16 an admin's key with a short list only reaches what the list covers", %{
    call: call,
    network: network
  } do
    reader =
      member(
        network,
        "boss",
        :person,
        ["role:partner"],
        ApiKeyProfiles.permissions("read", false) ++
          ~w(networks.area.manage networks.member.manage),
        true
      )

    assert "legal" in seen(call, reader)
    assert {"forbidden", _} = refused(propose(call, reader, "comercial"))

    # and the layer of the key says so to every use case, whatever tool let it through
    {:ok, config, _} = Composition.load_config(network)
    key = Tejente.Shared.Actor.agent("k", "u", ~w(knowledge.claim.read), network)
    deps = Composition.deps(network, config, acting: {"boss", key})
    actor = config.actors["boss"]

    assert deps.access.level(deps.scope, actor, "legal") == :read

    assert Composition.deps(network, config).access.level(deps.scope, actor, "legal") != nil
  end

  test "RP17 an agent of a reader reads the open area, gets nothing of the invisible sub-area", %{
    call: call,
    network: network
  } do
    ok(
      update(call, "role:reader", %{
        "set" => [%{"area" => "nominas", "visibility" => "invisible"}]
      })
    )

    ok(propose(call, "pat", "nominas"))
    token = full_key(network, "lia")
    give(call, "lia", "role:reader")

    assert "comercial" in seen(call, token)
    refute "nominas" in seen(call, token)

    listed = ok(call.(token, "list_claims", %{}))
    refute listed |> Jason.encode!() =~ "nominas"

    assert %{"violations" => [%{"code" => "area_not_found"}]} =
             ok(propose(call, token, "nominas"))
  end

  test "RP17 an invisible sub-area under a discoverable parent answers as what does not exist", %{
    call: call
  } do
    ok(
      update(call, "role:reader", %{
        "set" => [
          %{"area" => "comercial", "visibility" => "discoverable"},
          %{"area" => "nominas", "visibility" => "invisible"}
        ]
      })
    )

    answer = fn area ->
      {propose(call, "luis", area).body["violations"] |> hd() |> Map.fetch!("code"),
       call.("luis", "list_claims", %{"area" => area}).body
       |> Jason.encode!()
       |> String.replace(area, "X")}
    end

    assert answer.("nominas") == answer.("ghost")
    refute "nominas" in seen(call, "luis")
  end
end
