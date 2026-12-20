defmodule TejenteWeb.Mcp.PendingAcceptanceTest do
  # SPRINT-037 (PN19–PN25): the acceptance of the `pending` work over MCP and the new sources, in networks of
  # simulation made by this test (never Laura's), with the trays kept by their processes.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Pending.Application.ApplyChanges
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias TejenteWeb.Composition

  @areas [
    %{
      "id" => "projects",
      "owner" => "role:partner",
      "policy" => %{"level" => "reviewed", "defaultVisibility" => "role:partner"}
    },
    %{
      "id" => "finance",
      "owner" => "role:boss",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:boss"}
    }
  ]

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("pa"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:partner"]),
      "boss" =>
        member(
          network,
          "boss",
          :person,
          ["role:boss"],
          Tejente.Knowledge.Shared.Application.Permissions.permissions() ++
            ["networks.area.manage"],
          true
        ),
      # no role: sees neither area
      "eva" => member(network, "eva", :person, [])
    }

    call = fn who, tool, args -> call(port, Map.fetch!(tokens, who), network, tool, args) end
    {:ok, call: call, network: network}
  end

  defp rid, do: unique("req")

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp pending(call, who, args \\ %{}), do: ok(call.(who, "pending", args))
  defp items(body), do: Enum.flat_map(body["groups"], & &1["items"])
  defp listed(body), do: body |> items() |> Enum.map(&{&1["type"], &1["id"]}) |> Enum.sort()

  defp timeless(body), do: body |> JSON.encode!() |> String.replace(~r/"ageSeconds":\d+/, "")

  defp apply!(network) do
    {:ok, result} = ApplyChanges.run(Composition.scheduled_deps(network))
    assert result.failed == []
  end

  defp stored(network) do
    %{rows: rows} =
      Repo.query!(
        "SELECT type, object_id FROM knowledge.pending_items WHERE network_id = $1 ORDER BY 1, 2",
        [network]
      )

    Enum.map(rows, fn [type, id] -> {type, id} end)
  end

  defp events(network) do
    %{rows: [[n]]} =
      Repo.query!("SELECT count(*) FROM knowledge.events WHERE network_id = $1", [network])

    n
  end

  test "PN acceptance: five things wait, grouped, with what closes each; closing two takes them out",
       %{call: call, network: network} do
    handoff =
      ok(
        call.("pedro", "handoff", %{
          "action" => "send",
          "requestId" => rid(),
          "to" => "marta",
          "area" => "projects",
          "text" => "Please look at the facade of block B."
        })
      )["handoffId"]

    claim =
      ok(
        call.("pedro", "propose", %{
          "requestId" => rid(),
          "type" => "new",
          "area" => "projects",
          "text" => "Zone B facades use 8 cm of mineral wool.",
          "source" => %{"location" => "drive://x", "excerpt" => "8 cm"}
        })
      )["claimId"]

    gap =
      ok(
        call.("pedro", "report_gap", %{
          "requestId" => rid(),
          "question" => "Which anchors resist salt air?",
          "suggestedArea" => "projects"
        })
      )["gapId"]

    work =
      ok(
        call.("pedro", "work", %{
          "action" => "create",
          "requestId" => rid(),
          "area" => "projects",
          "title" => "Check the anchors",
          "assignees" => ["marta"]
        })
      )["workId"]

    document =
      ok(
        call.("pedro", "custody", %{
          "action" => "deposit",
          "requestId" => rid(),
          "area" => "projects",
          "title" => "Site minutes",
          "name" => "minutes.md",
          "text" => "Minutes of the meeting.",
          "shareWith" => ["marta"]
        })
      )["documentId"]

    before = events(network)
    body = pending(call, "marta")

    assert listed(body) ==
             Enum.sort([
               {"handoff", handoff},
               {"decision", claim},
               {"gap", gap},
               {"work", work},
               {"document", document}
             ])

    assert body["totals"]["total"] == 5

    assert body["totals"]["byType"] == %{
             "handoff" => 1,
             "decision" => 1,
             "gap" => 1,
             "work" => 1,
             "document" => 1,
             "expiring" => 0,
             "skill_update" => 0,
             "access" => 0,
             "pointer" => 0,
             "workflow" => 0,
             "case" => 0
           }

    for group <- body["groups"], do: assert(group["total"] == 1)

    for item <- items(body) do
      assert is_integer(item["ageSeconds"])
      assert %{"tool" => _, "action" => _, "arguments" => _} = item["closesWith"]
    end

    # nothing was run by reading
    assert events(network) == before

    assert %{"total" => 5, "mostUrgent" => "handoff"} =
             ok(call.("marta", "whoami", %{}))["pending"]

    outsider = pending(call, "eva")
    assert listed(outsider) == []
    assert outsider["totals"]["total"] == 0
    refute Map.has_key?(ok(call.("eva", "whoami", %{})), "pending")

    ok(
      call.("marta", "handoff", %{"action" => "ack", "requestId" => rid(), "handoffId" => handoff})
    )

    ok(call.("marta", "decide", %{"requestId" => rid(), "ids" => [claim], "action" => "approve"}))

    after_closing = pending(call, "marta")

    assert listed(after_closing) ==
             Enum.sort([{"gap", gap}, {"work", work}, {"document", document}])

    apply!(network)
    from_tray = pending(call, "marta")
    assert timeless(from_tray) == timeless(after_closing)
    refute {"handoff", handoff} in stored(network)
    refute {"decision", claim} in stored(network)
  end

  test "PN21 PN20 an access request reaches only the owner, and leaves when cancelled or decided",
       %{
         call: call,
         network: network
       } do
    ok(
      call.("boss", "manage_areas", %{
        "action" => "update",
        "areaId" => "finance",
        "visibility" => "discoverable"
      })
    )

    # the tray exists before anything is asked
    assert items(pending(call, "boss")) == []
    apply!(network)

    ask = fn ->
      ok(
        call.("eva", "access", %{
          "action" => "request",
          "requestId" => rid(),
          "area" => "finance",
          "reason" => "To prepare the offer."
        })
      )["id"]
    end

    first = ask.()
    apply!(network)
    assert [%{"type" => "access", "id" => ^first} = item] = items(pending(call, "boss"))
    assert item["summary"] =~ "eva"
    assert item["summary"] =~ "To prepare the offer."
    assert item["closesWith"]["tool"] == "decide"
    for other <- ~w(marta eva), do: assert(listed(pending(call, other)) == [], other)

    ok(call.("eva", "access", %{"action" => "cancel", "requestId" => rid(), "id" => first}))
    assert items(pending(call, "boss")) == []
    apply!(network)
    refute {"access", first} in stored(network)

    second = ask.()
    apply!(network)
    assert {"access", second} in stored(network)

    ok(
      call.("boss", "decide", %{
        "requestId" => rid(),
        "ids" => [second],
        "action" => "reject",
        "reason" => "Not yet."
      })
    )

    apply!(network)
    refute {"access", second} in stored(network)
    refute Enum.any?(items(pending(call, "boss")), &(&1["type"] == "access"))
  end

  test "PN23 PN19 a pointer proposal and an outdated skill leave with their tools", %{
    call: call,
    network: network
  } do
    ok(
      call.("marta", "entity", %{
        "action" => "types",
        "op" => "declare",
        "requestId" => rid(),
        "area" => "projects",
        "name" => "ledger",
        "kind" => "generic"
      })
    )

    entity =
      ok(
        call.("marta", "entity", %{
          "action" => "create",
          "requestId" => rid(),
          "area" => "projects",
          "type" => "ledger",
          "name" => "Ledger"
        })
      )["entityId"]

    pointer =
      ok(
        call.("pedro", "pointer", %{
          "action" => "create",
          "requestId" => rid(),
          "area" => "projects",
          "name" => "Client balance",
          "description" => "What a client owes.",
          "destination" => entity,
          "procedure" => "Open the sheet."
        })
      )["pointerId"]

    release = fn version ->
      skill =
        ok(
          call.("pedro", "skill", %{
            "action" => "publish",
            "requestId" => rid(),
            "area" => "projects",
            "name" => "close-month",
            "version" => version,
            "text" => "---\nname: close-month\ndescription: close\n---\nSteps #{version}.",
            "confirm" => true
          })
        )

      ok(
        call.("marta", "decide", %{
          "requestId" => rid(),
          "ids" => [skill["versionId"]],
          "action" => "approve"
        })
      )

      skill["skillId"]
    end

    report = fn version ->
      package =
        ok(
          call.("marta", "skill", %{
            "action" => "install",
            "area" => "projects",
            "name" => "close-month",
            "version" => version
          })
        )

      ok(
        call.("marta", "skill", %{
          "action" => "report",
          "area" => "projects",
          "name" => "close-month",
          "version" => version,
          "sha256" => package["sha256"]
        })
      )
    end

    skill = release.("1.0.0")
    report.("1.0.0")
    release.("1.1.0")

    body = pending(call, "marta")

    assert [%{"id" => ^pointer}] = Enum.filter(items(body), &(&1["type"] == "pointer"))

    # the notice the network sent about the skill is the same matter: one item
    assert [%{"id" => ^skill} = outdated] =
             Enum.filter(items(body), &(&1["type"] == "skill_update"))

    assert outdated["closesWith"]["tool"] == "skill"
    refute Enum.any?(items(body), &(&1["type"] == "handoff"))

    apply!(network)
    assert timeless(pending(call, "marta")) == timeless(body)

    ok(
      call.("marta", "decide", %{"requestId" => rid(), "ids" => [pointer], "action" => "approve"})
    )

    report.("1.1.0")
    apply!(network)

    closed = pending(call, "marta")
    refute Enum.any?(items(closed), &(&1["type"] in ["pointer", "skill_update"]))
    refute Enum.any?(stored(network), fn {type, _} -> type in ["pointer", "skill_update"] end)
  end
end
