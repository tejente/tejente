defmodule TejenteWeb.Mcp.PendingToolsTest do
  # SPRINT-035 (PN1–PN9): the `pending` tool as an MCP client uses it, over HTTP, in networks of simulation
  # made by this test.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias TejenteWeb.ApiKeyProfiles
  alias TejenteWeb.Composition
  alias TejenteWeb.Mcp.Definitions

  @areas [
    %{
      "id" => "projects",
      "owner" => "role:partner",
      "policy" => %{"level" => "reviewed", "defaultVisibility" => "role:partner"}
    },
    # the agent "bot" decides here, by delegation only
    %{
      "id" => "building",
      "owner" => "role:manager",
      "policy" => %{
        "defaultVisibility" => "role:crew",
        "delegations" => [%{"to" => "bot", "actions" => ["approve", "close_gap", "renew"]}]
      }
    }
  ]

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("pn"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:partner", "role:crew"]),
      "bot" => member(network, "bot", :agent, ["role:crew"]),
      "outsider" => member(network, "outsider", :agent, []),
      # a key from before `pending` existed: every other knowledge capability
      "old" =>
        member(
          network,
          "old",
          :agent,
          ["role:partner"],
          Permissions.permissions() -- ["knowledge.pending.read"]
        ),
      "narrow" =>
        member(network, "narrow", :agent, ["role:partner"], [
          "knowledge.pending.read",
          "knowledge.work.read"
        ])
    }

    call = fn who, tool, args -> call(port, Map.fetch!(tokens, who), network, tool, args) end
    {:ok, call: call, network: network}
  end

  defp rid, do: unique("req")

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp propose(call, who, area, text) do
    ok(
      call.(who, "propose", %{
        "requestId" => rid(),
        "type" => "new",
        "area" => area,
        "text" => text,
        "source" => %{"location" => "drive://x", "excerpt" => text}
      })
    )["claimId"]
  end

  # one pending thing of each kind for `to`, in `area`, left by `from`
  defp scenario(call, from, to, area) do
    handoff =
      ok(
        call.(from, "handoff", %{
          "action" => "send",
          "requestId" => rid(),
          "to" => to,
          "area" => area,
          "text" => "Please look at this."
        })
      )["handoffId"]

    claim = propose(call, from, area, "Zone B facades use 8 cm of mineral wool.")

    gap =
      ok(
        call.(from, "report_gap", %{
          "requestId" => rid(),
          "question" => "Which anchors resist salt air?",
          "suggestedArea" => area
        })
      )["gapId"]

    work =
      ok(
        call.(from, "work", %{
          "action" => "create",
          "requestId" => rid(),
          "area" => area,
          "title" => "Check the anchors",
          "assignees" => [to]
        })
      )["workId"]

    document =
      ok(
        call.(from, "custody", %{
          "action" => "deposit",
          "requestId" => rid(),
          "area" => area,
          "title" => "Site minutes",
          "name" => "minutes.md",
          "text" => "# Minutes",
          "shareWith" => [to]
        })
      )["documentId"]

    %{decision: claim, handoff: handoff, gap: gap, work: work, document: document}
  end

  defp items(body), do: Enum.flat_map(body["groups"], & &1["items"])
  defp by_type(body), do: Map.new(items(body), &{&1["type"], &1})

  # every table of the core that holds something of this network, but the trays of `pending`: a derived
  # copy, which the first call of a key asks for (PN12)
  defp snapshot(network) do
    %{rows: tables} =
      Repo.query!(
        "SELECT table_name FROM information_schema.columns WHERE table_schema = 'knowledge' " <>
          "AND column_name = 'network_id' AND table_name NOT LIKE 'pending_%' ORDER BY table_name",
        []
      )

    for [table] <- tables do
      %{rows: [[digest]]} =
        Repo.query!(
          "SELECT md5(coalesce(string_agg(t::text, '' ORDER BY t::text), '')) " <>
            "FROM knowledge.#{table} t WHERE network_id = $1",
          [network]
        )

      {table, digest}
    end
  end

  test "PN1 the five kinds come grouped with totals, age and the call that closes each", %{
    call: call
  } do
    ids = scenario(call, "pedro", "marta", "projects")
    body = ok(call.("marta", "pending", %{}))

    assert body["totals"]["total"] == 5

    assert body["totals"]["byType"] == %{
             "decision" => 1,
             "handoff" => 1,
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

    refute body["nextCursor"]
    found = by_type(body)

    for {type, id} <- ids do
      item = found[Atom.to_string(type)]
      assert %{"id" => ^id, "area" => "projects", "since" => _, "urgency" => _} = item
      assert item["ageSeconds"] >= 0 and item["summary"] != ""
      assert %{"tool" => _, "action" => _, "arguments" => _} = item["closesWith"]
    end

    # IE7: completed with everything it needs, no closesWith sends a field its action refuses
    for %{"closesWith" => %{"tool" => tool, "arguments" => args} = closes} <- items(body) do
      sent = Enum.reduce(closes["needs"], args, &Map.put(&2, &1, "x"))
      tool = String.to_existing_atom(tool)
      checked = TejenteWeb.Mcp.Input.check(tool, sent)
      refute inspect(checked) =~ "is not a field of", "#{tool} #{inspect(sent)}"
    end

    assert Enum.map(items(body), & &1["urgency"]) == ~w(blocks blocks blocks normal normal)

    # each closesWith, completed with what it needs, is a call the tool takes
    for type <- ~w(handoff decision) do
      %{"tool" => tool, "arguments" => args} = found[type]["closesWith"]
      ok(call.("marta", tool, Map.put(args, "requestId", rid())))
    end

    after_closing = ok(call.("marta", "pending", %{}))
    assert after_closing["totals"]["total"] == 3

    assert after_closing |> items() |> Enum.map(& &1["type"]) |> Enum.sort() ==
             ~w(document gap work)

    %{"tool" => tool, "arguments" => args} = by_type(after_closing)["document"]["closesWith"]
    ok(call.("marta", tool, args))
    assert ok(call.("marta", "pending", %{}))["totals"]["total"] == 2
  end

  test "PN1 an agent decides what was delegated to it", %{call: call} do
    ids = scenario(call, "pedro", "bot", "building")
    found = by_type(ok(call.("bot", "pending", %{})))

    assert found["decision"]["id"] == ids.decision
    assert found["gap"]["id"] == ids.gap
    assert found["work"]["id"] == ids.work
    assert found["handoff"]["id"] == ids.handoff
    assert found["document"]["id"] == ids.document
  end

  test "PN2 pending changes no state and emits no event", %{call: call, network: network} do
    scenario(call, "pedro", "marta", "projects")
    before = snapshot(network)

    ok(call.("marta", "pending", %{}))
    ok(call.("marta", "pending", %{"summary" => true}))
    ok(call.("marta", "pending", %{"types" => ["work"], "area" => "projects", "limit" => 1}))

    assert snapshot(network) == before
  end

  test "PN4 PN7 who does not see the area gets none of it, and the same not_found", %{call: call} do
    scenario(call, "pedro", "marta", "projects")

    assert %{"totals" => %{"total" => 0}, "groups" => []} = ok(call.("outsider", "pending", %{}))
    assert %{"totals" => %{"total" => 0}} = ok(call.("outsider", "pending", %{"summary" => true}))

    hidden = call.("outsider", "pending", %{"area" => "projects"})
    missing = call.("outsider", "pending", %{"area" => "nowhere"})
    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} = hidden
    assert %{error?: true, body: %{"error" => %{"code" => ^code, "message" => other}}} = missing
    assert code == "area_not_found"
    assert String.replace(message, "projects", "nowhere") == other
  end

  test "PN1 a reply to my handoff waits for me and closes with ack", %{call: call} do
    handoff =
      ok(
        call.("marta", "handoff", %{
          "action" => "send",
          "requestId" => rid(),
          "to" => "pedro",
          "area" => "projects",
          "text" => "Is it ready?"
        })
      )["handoffId"]

    assert items(ok(call.("marta", "pending", %{}))) == []

    ok(
      call.("pedro", "handoff", %{
        "action" => "reply",
        "requestId" => rid(),
        "handoffId" => handoff,
        "text" => "Yes, since Friday."
      })
    )

    assert [%{"type" => "handoff", "id" => ^handoff} = item] =
             items(ok(call.("marta", "pending", %{})))

    assert item["summary"] == "Reply from pedro to your handoff: Yes, since Friday."
    ok(call.("marta", "handoff", Map.put(item["closesWith"]["arguments"], "requestId", rid())))
    assert items(ok(call.("marta", "pending", %{}))) == []
  end

  test "PN6 the assigned work and its handoff are one", %{call: call} do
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

    assert [%{"type" => "work", "id" => ^work, "closesWith" => %{"tool" => "handoff"} = closes}] =
             items(ok(call.("marta", "pending", %{})))

    ok(call.("marta", "handoff", Map.put(closes["arguments"], "requestId", rid())))

    assert [%{"type" => "work", "urgency" => "normal", "closesWith" => %{"tool" => "work"}}] =
             items(ok(call.("marta", "pending", %{})))
  end

  test "PN9 without the permission there is no tool; without a source's, no item of it", %{
    call: call
  } do
    scenario(call, "pedro", "narrow", "projects")

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             call.("old", "pending", %{})

    body = ok(call.("narrow", "pending", %{}))
    assert body["totals"]["byType"] == %{"work" => 1}
    assert [%{"type" => "work", "closesWith" => %{"tool" => "work"}}] = items(body)
  end

  test "PN9 pending is part of the read profile and of no stored list" do
    assert "knowledge.pending.read" in ApiKeyProfiles.permissions("read", false)
    assert "knowledge.pending.read" in ApiKeyProfiles.for_scopes(["read"])
  end

  test "PN8 proposals that decide takes together carry their ids", %{call: call} do
    a = propose(call, "pedro", "projects", "Anchors are stainless steel A4.")
    b = propose(call, "pedro", "projects", "The membrane lets vapour through.")

    body = ok(call.("marta", "pending", %{}))

    for item <- items(body) do
      assert item["closesWith"]["batch"] == true
      assert Enum.sort(item["closesWith"]["batchIds"]) == Enum.sort([a, b])
    end

    ids = hd(items(body))["closesWith"]["batchIds"]

    assert %{"results" => [%{"ok" => true}, %{"ok" => true}]} =
             ok(
               call.("marta", "decide", %{
                 "requestId" => rid(),
                 "ids" => ids,
                 "action" => "approve"
               })
             )
  end

  test "PN8 a skill version and a pointer carry no batch hint", %{call: call} do
    entity_type = %{
      "action" => "types",
      "op" => "declare",
      "requestId" => rid(),
      "area" => "projects",
      "name" => "book",
      "kind" => "generic"
    }

    ok(call.("marta", "entity", entity_type))

    entity =
      ok(
        call.("marta", "entity", %{
          "action" => "create",
          "requestId" => rid(),
          "area" => "projects",
          "type" => "book",
          "name" => "Ledger"
        })
      )["entityId"]

    pointer =
      ok(
        call.("pedro", "pointer", %{
          "action" => "create",
          "requestId" => rid(),
          "area" => "projects",
          "name" => "Balance",
          "description" => "Where the balance lives.",
          "destination" => entity,
          "procedure" => "Open the sheet."
        })
      )["pointerId"]

    version =
      ok(
        call.("pedro", "skill", %{
          "action" => "publish",
          "requestId" => rid(),
          "area" => "projects",
          "name" => "month-close",
          "version" => "1.0.0",
          "text" => "---\nname: month-close\ndescription: close\n---\nSteps.",
          "confirm" => true
        })
      )["versionId"]

    claim = propose(call, "pedro", "projects", "Anchors are stainless steel A4.")

    listed = items(ok(call.("marta", "pending", %{})))

    # a pointer is listed since PN23, to be decided on its own; a skill version is no source of `pending`
    refute Enum.any?(listed, &(&1["id"] == version))
    assert Enum.sort(Enum.map(listed, & &1["id"])) == Enum.sort([claim, pointer])
    for item <- listed, do: refute(Map.has_key?(item["closesWith"], "batch"))
  end

  @tag timeout: 300_000
  test "PN19 pending filters by every type its schema offers, skill_update included", %{
    call: call
  } do
    [%{enum: types}] = Definitions.Pending.schema().properties.types.items.anyOf
    assert "skill_update" in types

    for type <- types do
      assert %{error?: false} = call.("marta", "pending", %{"types" => [type]}), type
    end
  end

  test "PN3 PN5 thousands: exact totals, a summary that does not grow and pages that add up", %{
    call: call,
    network: network
  } do
    seed(network, 1500)

    {micros, summary} = :timer.tc(fn -> ok(call.("marta", "pending", %{"summary" => true})) end)
    IO.puts("pending summary of 3000: #{div(micros, 1000)} ms")
    assert summary["totals"]["total"] == 3000
    assert summary["totals"]["byUrgency"] == %{"blocks" => 1500, "expires" => 0, "normal" => 1500}
    refute summary["groups"]

    assert [%{"type" => "handoff", "total" => 1500} = handoffs, %{"type" => "gap"}] =
             summary["types"]

    assert handoffs["oldest"]["id"] == "handoff_1500"
    assert handoffs["nextExpiry"]["id"] == "handoff_1"
    assert byte_size(JSON.encode!(summary)) < 1500

    first = ok(call.("marta", "pending", %{}))
    assert Enum.map(items(first), & &1["id"]) == Enum.map(1500..1481//-1, &"handoff_#{&1}")

    # every page of one type is the whole of it
    seen = walk(call, %{"types" => ["gap"]}, nil, [])
    assert length(seen) == 1500
    assert length(Enum.uniq(seen)) == 1500

    # the same cursor goes from what blocks into what does not
    seen = walk(call, %{}, nil, [], 80)
    assert length(Enum.uniq(seen)) == 1600

    assert %{error?: true, body: %{"error" => %{"message" => "limit" <> _}}} =
             call.("marta", "pending", %{"limit" => 0})
  end

  defp walk(call, args, cursor, seen, pages \\ :all) do
    # a cursor that does not move would never end
    assert length(seen) <= 3000

    args = if cursor, do: Map.put(args, "cursor", cursor), else: args
    body = ok(call.("marta", "pending", args))
    seen = seen ++ Enum.map(items(body), & &1["id"])
    pages = if pages == :all, do: :all, else: pages - 1

    cond do
      pages == 0 -> seen
      next = body["nextCursor"] -> walk(call, Map.delete(args, "cursor"), next, seen, pages)
      true -> seen
    end
  end

  # written straight to the stores: the tools would take minutes and hit the handoff limit (HO7)
  defp seed(network, n) do
    {:ok, config, _status} = Composition.load_config(network)
    d = Composition.deps(network, config)
    now = DateTime.utc_now()

    {:ok, _} =
      d.uow.in_area(d.scope, "projects", fn tx ->
        for i <- 1..n do
          at = DateTime.add(now, -i)

          :ok =
            d.handoffs.save(tx, %Handoff{
              id: "handoff_#{i}",
              sender: "pedro",
              to: "marta",
              anchor: %{type: :area, id: "projects"},
              area: "projects",
              created_at: at,
              expires_at: DateTime.add(now, 86_400 + i),
              messages: [
                %{
                  by: "pedro",
                  key: "muse",
                  key_id: "k",
                  text: "n#{i}",
                  from_sender?: true,
                  at: at
                }
              ]
            })

          :ok =
            d.gaps.save(tx, %Gap{
              id: "gap_#{i}",
              question: "Question #{i}?",
              area: "projects",
              state: :open
            })
        end

        {:ok, :seeded}
      end)
  end
end
