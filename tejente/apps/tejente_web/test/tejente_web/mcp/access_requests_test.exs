defmodule TejenteWeb.Mcp.AccessRequestsTest do
  # SPRINT-033 (AR1-AR9, ADR-069): the governed access request and temporary access, over MCP, in networks of
  # simulation made by this test (never Laura's), with a controlled clock for the knowledge of the network.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.AccessRequests.Application.ExpireGrants
  alias Tejente.Knowledge.Search.Application.ListPending
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoEventStore
  alias TejenteWeb.ApiKeyProfiles
  alias TejenteWeb.Composition

  defmodule ControlledClock do
    @moduledoc false
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.Clock
    @key {__MODULE__, :now}

    @impl true
    def now(_scope), do: :persistent_term.get(@key)

    def set(now), do: :persistent_term.put(@key, now)
    def clear, do: :persistent_term.erase(@key)
  end

  @boss ~w(knowledge.area.read knowledge.claim.read knowledge.claim.propose knowledge.claim.decide
           knowledge.claim.explore knowledge.handoff.read knowledge.access.read knowledge.access.write
           networks.area.manage networks.member.manage networks.role.read networks.role.write)

  # who asks: no role, no admin; it reads, follows its handoffs and asks
  @asker ~w(knowledge.area.read knowledge.claim.read knowledge.claim.explore knowledge.handoff.read
            knowledge.handoff.write knowledge.access.read knowledge.access.write networks.role.read
            knowledge.claim.decide knowledge.claim.propose)

  # a key that changes nothing in the areas: capped at read whatever its person is given
  @reading ~w(knowledge.area.read knowledge.claim.read knowledge.access.read knowledge.access.write
              networks.role.read)

  @areas [
    %{
      "id" => "comercial",
      "owner" => "role:boss",
      "policy" => %{"level" => "open", "defaultVisibility" => "internal"}
    },
    %{"id" => "ofertas", "parent" => "comercial", "owner" => "role:boss"},
    %{"id" => "nominas", "parent" => "comercial", "owner" => "role:boss"},
    %{
      "id" => "margenes",
      "parent" => "comercial",
      "owner" => "role:boss",
      "policy" => %{"forbiddenData" => ["email"]}
    },
    %{
      "id" => "direccion",
      "parent" => "comercial",
      "owner" => "role:boss",
      "policy" => %{"defaultVisibility" => "role:director"}
    },
    %{
      "id" => "finanzas",
      "owner" => "role:boss",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:boss"}
    }
  ]

  @now ~U[2026-12-18 10:00:00.000Z]
  @hour ~U[2026-12-18 11:00:00Z]
  @secret "To prepare the offer for the Zurbaran wholesale client."

  @comercial "Wholesale clients receive twelve percent discount."
  @ofertas "Summer offer ends on the thirty first of August."
  @nominas "Payroll paid twenty eighth monthly."
  @margenes "Margin floor is eighteen percent."
  @direccion "Board meets the first Monday."
  @reserved "Key account Acme pays at ninety days."

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    original = Application.get_env(:tejente_web, Composition)
    ControlledClock.set(@now)

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.put(original || [], :clock, ControlledClock)
    )

    on_exit(fn ->
      ControlledClock.clear()

      if original,
        do: Application.put_env(:tejente_web, Composition, original),
        else: Application.delete_env(:tejente_web, Composition)
    end)

    {:ok, Map.put(world(port), :port, port)}
  end

  defp world(port) do
    network = create_network(unique("access"), @areas)
    seed_roles(network, ["role:director"])

    tokens = %{
      "admin" => member(network, "root", :person, [], @boss, true),
      "boss" => member(network, "boss", :person, ["role:boss", "role:director"], @boss),
      "other" => member(network, "other", :person, [], @boss),
      "asker" => member(network, "asker", :agent, [], @asker),
      "reader" => member(network, "lector", :person, [], @reading)
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    w = %{network: network, call: call}

    claims =
      for {area, text} <- [
            {"comercial", @comercial},
            {"ofertas", @ofertas},
            {"nominas", @nominas},
            {"margenes", @margenes},
            {"direccion", @direccion}
          ],
          into: %{},
          do: {area, publish(w, area, text)}

    reserved = publish(w, "comercial", @reserved, "role:director")

    for {area, value} <- [
          {"comercial", "discoverable"},
          {"nominas", "invisible"},
          {"margenes", "discoverable"},
          {"finanzas", "invisible"}
        ],
        do:
          ok(
            call.("boss", "manage_areas", %{
              "action" => "update",
              "areaId" => area,
              "visibility" => value
            })
          )

    Map.merge(w, %{claims: Map.put(claims, "reserved", reserved)})
  end

  defp publish(w, area, text, visibility \\ nil) do
    args = %{
      "requestId" => unique("pub"),
      "type" => "new",
      "area" => area,
      "text" => text,
      "source" => %{"location" => "drive://#{area}", "excerpt" => text}
    }

    args = if visibility, do: Map.put(args, "visibility", visibility), else: args
    ok(w.call.("boss", "propose", args))["claimId"]
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} = result
    {code, message}
  end

  defp ask(w, who, area, extra \\ %{}) do
    w.call.(
      who,
      "access",
      Map.merge(
        %{
          "action" => "request",
          "requestId" => unique("ask"),
          "area" => area,
          "reason" => @secret
        },
        extra
      )
    )
  end

  defp decide(w, who, id, action, extra \\ %{}) do
    args =
      Map.merge(%{"requestId" => unique("dec"), "ids" => [id], "action" => action}, extra)

    %{"results" => [result]} = ok(w.call.(who, "decide", args))
    result
  end

  defp approve!(w, id, extra \\ %{}) do
    assert %{"ok" => true} = result = decide(w, "boss", id, "approve", extra)
    result
  end

  defp read(w, who, area),
    do: w.call.(who, "get_claim", %{"id" => Map.fetch!(w.claims, area)})

  defp reads?(w, who, area), do: not read(w, who, area).error?

  defp get(w, who, id), do: ok(w.call.(who, "access", %{"action" => "get", "id" => id}))

  defp revoke(w, who, id),
    do:
      w.call.(who, "access", %{
        "action" => "revoke",
        "requestId" => unique("rev"),
        "id" => id,
        "reason" => "The project ended."
      })

  defp inbox(w, who), do: ok(w.call.(who, "handoff", %{"action" => "inbox"}))["handoffs"]

  defp effective(w, who, area) do
    [entry] = ok(w.call.(who, "role", %{"action" => "effective", "area" => area}))["areas"]
    entry
  end

  defp deps(w), do: Composition.scheduled_deps(w.network)

  defp events(w),
    do:
      Scope.new(w.network)
      |> EctoEventStore.read(%{})
      |> Enum.filter(&String.starts_with?(&1.stream, "access:"))

  # --- AR1, AR2, AR3 ------------------------------------------------------------

  test "AR1 AR3 a door is asked for and only its owner sees it pending, with who, what for and level",
       w do
    refute reads?(w, "asker", "comercial")
    question = %{"question" => "Wholesale clients receive discount percent?"}
    found = ok(w.call.("asker", "search", question))
    assert Enum.any?(found["doors"], &(&1["area"] == "comercial"))
    assert found["guidance"] =~ "access tool"
    assert %{"id" => "areq_" <> _ = id, "state" => "pending"} = ok(ask(w, "asker", "comercial"))

    review = ok(w.call.("boss", "explore", %{"mode" => "to_review"}))
    assert [item] = review["access"]
    assert review["totals"]["access"] == 1

    assert %{
             "id" => ^id,
             "area" => "comercial",
             "requester" => "asker",
             "reason" => @secret,
             "level" => "read"
           } = item

    assert item["agent"]

    {:ok, pending} = ListPending.run(deps(w), "boss", %{})
    assert [%{type: :access, id: ^id, area: "comercial", who: "asker"} = listed] = pending.items
    assert listed.view.level == :read
    assert listed.view.reason == @secret
    assert pending.counts.access == 1

    # who decides nothing there does not see it, and neither does who asked
    for who <- ["other", "asker"] do
      review = ok(w.call.(who, "explore", %{"mode" => "to_review"}))
      refute Map.has_key?(review, "access")
      refute Map.has_key?(review["totals"], "access")
    end

    {:ok, mine} = ListPending.run(deps(w), "other", %{})
    assert mine.items == []
    refute Map.has_key?(mine.counts, :access)

    assert {"not_found", _} =
             refused(w.call.("other", "access", %{"action" => "get", "id" => id}))

    assert ok(w.call.("other", "access", %{"action" => "list"}))["requests"] == []

    assert [%{"id" => ^id, "mine" => true}] =
             ok(w.call.("asker", "access", %{"action" => "list"}))["requests"]

    assert [%{"id" => ^id, "mine" => false}] =
             ok(w.call.("boss", "access", %{"action" => "list"}))["requests"]
  end

  test "AR1 invisible and missing areas answer the same; one open request per person and area",
       w do
    {code, invisible} = refused(ask(w, "asker", "finanzas"))
    assert code == "not_found"
    assert {"not_found", missing} = refused(ask(w, "asker", "ghost"))
    assert String.replace(invisible, "finanzas", "ghost") == missing

    assert {"not_found", hidden} = refused(ask(w, "asker", "nominas"))
    assert String.replace(hidden, "nominas", "ghost") == missing

    assert {"invalid_input", _} = refused(ask(w, "boss", "comercial"))

    %{"id" => id} = ok(ask(w, "asker", "comercial"))
    assert {"conflict", message} = refused(ask(w, "asker", "comercial"))
    assert message =~ id

    assert {"invalid_input", _} = refused(ask(w, "asker", "margenes", %{"reason" => "  "}))
    assert {"invalid_input", _} = refused(ask(w, "asker", "margenes", %{"level" => "write"}))

    mail = %{"reason" => "Write to luis@example.com about it."}
    assert {"forbidden_data", _} = refused(ask(w, "asker", "margenes", mail))

    past = %{"until" => "2026-12-18T09:00:00Z"}
    assert {"invalid_input", _} = refused(ask(w, "asker", "margenes", past))
  end

  test "AR2 only who asked cancels, and only while pending", w do
    %{"id" => id} = ok(ask(w, "asker", "comercial"))
    cancel = %{"action" => "cancel", "requestId" => unique("c"), "id" => id}

    assert {"forbidden", _} = refused(w.call.("boss", "access", cancel))
    assert {"not_found", _} = refused(w.call.("other", "access", cancel))
    assert %{"state" => "cancelled"} = ok(w.call.("asker", "access", cancel))

    again = Map.put(cancel, "requestId", unique("c"))
    assert {"invalid_transition", _} = refused(w.call.("asker", "access", again))
    assert %{"ok" => false} = decide(w, "boss", id, "approve")
    # cancelled, so it can be asked again
    assert %{"state" => "pending"} = ok(ask(w, "asker", "comercial"))
  end

  # --- AR4, AR5 -----------------------------------------------------------------

  test "AR4 AR5 temporary access: it reads once approved and stops at its end with no process",
       w do
    %{"id" => id} = ok(ask(w, "asker", "comercial"))
    approve!(w, id, %{"validUntil" => DateTime.to_iso8601(@hour)})

    assert reads?(w, "asker", "comercial")
    assert [%{"anchor" => %{"type" => "access_request", "id" => ^id}} = told] = inbox(w, "asker")
    assert hd(told["messages"])["text"] =~ "approved"
    assert told["anchorVisible"]

    ControlledClock.set(~U[2026-12-18 10:59:59.000Z])
    assert reads?(w, "asker", "comercial")

    # the end arrives: no periodic process has run
    ControlledClock.set(~U[2026-12-18 11:00:00.000Z])
    refute reads?(w, "asker", "comercial")
    assert events(w) |> Enum.map(& &1.type) == ["AccessRequested", "AccessGranted"]

    record = get(w, "boss", id)
    assert record["state"] == "expired"
    assert record["grant"]["current"] == false
    assert record["decidedBy"] == "boss"
    assert record["requester"] == "asker"
    assert record["reason"] == @secret

    assert Enum.map(record["history"], &{&1["action"], &1["by"]}) == [
             {"requested", "asker"},
             {"approved", "boss"},
             {"expired", nil}
           ]

    # the periodic process only closes the record and tells
    assert {:ok, %{expired: [_]}} = ExpireGrants.run(deps(w))
    assert {:ok, %{expired: []}} = ExpireGrants.run(deps(w))
    assert List.last(events(w)).type == "AccessExpired"
    assert Enum.any?(inbox(w, "asker"), &(hd(&1["messages"])["text"] =~ "ended"))

    assert %{"action" => "expired", "by" => "system"} =
             List.last(get(w, "asker", id)["history"])

    # and what was lost can be asked again
    assert %{"state" => "pending"} = ok(ask(w, "asker", "comercial"))
  end

  test "AR4 the end asked rules when the owner gives none", w do
    until = %{"until" => DateTime.to_iso8601(@hour)}
    %{"id" => id} = ok(ask(w, "asker", "comercial", until))
    approve!(w, id)
    assert get(w, "boss", id)["grant"]["until"] =~ "2026-12-18T11:00:00"

    ControlledClock.set(~U[2026-12-18 11:00:01.000Z])
    refute reads?(w, "asker", "comercial")
  end

  test "AR4 rejecting tells who asked and grants nothing; only the owner decides, one by one",
       w do
    %{"id" => id} = ok(ask(w, "asker", "comercial"))

    assert %{"ok" => false, "error" => %{"code" => "not_found"}} =
             decide(w, "other", id, "approve")

    assert %{"ok" => false, "error" => %{"code" => "forbidden"}} =
             decide(w, "asker", id, "approve")

    assert %{"ok" => false, "error" => %{"code" => "reason_required"}} =
             decide(w, "boss", id, "reject")

    %{"id" => second} = ok(ask(w, "reader", "comercial"))

    for action <- ["approve", "reject"] do
      batch = %{
        "requestId" => unique("batch"),
        "ids" => [id, second],
        "action" => action,
        "reason" => "no"
      }

      assert {"invalid_input", message} = refused(w.call.("boss", "decide", batch))
      assert message =~ "one by one"
    end

    assert %{"ok" => true} = decide(w, "boss", id, "reject", %{"reason" => "Not this quarter."})
    refute reads?(w, "asker", "comercial")
    assert [handoff] = inbox(w, "asker")
    assert hd(handoff["messages"])["text"] =~ "Not this quarter."

    record = get(w, "asker", id)
    assert record["state"] == "rejected"
    assert record["decisionReason"] == "Not this quarter."
    refute record["grant"]

    assert %{"ok" => false, "error" => %{"code" => "invalid_transition"}} =
             decide(w, "boss", id, "approve")
  end

  # --- AR6 ----------------------------------------------------------------------

  test "AR6 a grant opens open sub-areas, never a closed one nor a claim of a role it lacks", w do
    %{"id" => id} = ok(ask(w, "asker", "comercial"))
    approve!(w, id)

    assert reads?(w, "asker", "comercial")
    assert reads?(w, "asker", "ofertas")
    # invisible, discoverable of its own and narrower audience
    refute reads?(w, "asker", "nominas")
    refute reads?(w, "asker", "margenes")
    refute reads?(w, "asker", "direccion")
    refute reads?(w, "asker", "reserved")

    areas = ok(w.call.("asker", "list_areas", %{}))["areas"]
    refute Enum.any?(areas, &(&1["id"] == "nominas"))
    # a closed one that shows as a door is asked for and approved apart
    %{"id" => own} = ok(ask(w, "asker", "margenes"))
    approve!(w, own)
    assert reads?(w, "asker", "margenes")
    refute reads?(w, "asker", "nominas")
  end

  # --- AR5: the key ---------------------------------------------------------------

  test "AR5 an agent never goes above its key, whatever its person is given", w do
    %{"id" => id} = ok(ask(w, "reader", "comercial", %{"level" => "propose"}))
    approve!(w, id)

    assert reads?(w, "reader", "comercial")
    # the person was given `propose`; the key, which changes nothing, leaves it at `read`
    entry = effective(w, "reader", "comercial")
    assert entry["level"] == "read"
    assert %{"person" => "propose", "ceiling" => "read", "level" => "read"} = entry["keyLimit"]

    assert {"forbidden", _} =
             refused(
               w.call.("reader", "propose", %{
                 "requestId" => unique("p"),
                 "type" => "new",
                 "area" => "comercial",
                 "text" => "Should not be written.",
                 "source" => %{"location" => "drive://x"}
               })
             )
  end

  test "AR5 a propose grant lets a key that may propose do it", w do
    %{"id" => id} = ok(ask(w, "asker", "comercial", %{"level" => "propose"}))
    approve!(w, id)

    assert %{"claimId" => _} =
             ok(
               w.call.("asker", "propose", %{
                 "requestId" => unique("p"),
                 "type" => "new",
                 "area" => "comercial",
                 "text" => "Clients from abroad pay in advance.",
                 "source" => %{"location" => "drive://x"}
               })
             )
  end

  # --- AR7 ------------------------------------------------------------------------

  test "AR7 the owner revokes a grant in force and the record says it", w do
    %{"id" => id} = ok(ask(w, "asker", "comercial"))
    assert {"invalid_transition", _} = refused(revoke(w, "boss", id))
    approve!(w, id)

    assert {"forbidden", _} = refused(revoke(w, "asker", id))
    assert {"not_found", _} = refused(revoke(w, "other", id))
    assert %{"state" => "revoked"} = ok(revoke(w, "boss", id))

    refute reads?(w, "asker", "comercial")
    assert {"invalid_transition", _} = refused(revoke(w, "boss", id))

    record = get(w, "asker", id)
    assert record["grant"]["state"] == "revoked"
    assert record["grant"]["closedBy"] == "boss"

    assert %{"action" => "revoked", "by" => "boss", "reason" => "The project ended."} =
             List.last(record["history"])

    assert Enum.any?(inbox(w, "asker"), &(hd(&1["messages"])["text"] =~ "revoked"))
  end

  # --- AR8 ------------------------------------------------------------------------

  test "AR8 role effective explains the grant with its end and role preview counts it", w do
    %{"id" => id} = ok(ask(w, "asker", "comercial"))
    approve!(w, id, %{"validUntil" => DateTime.to_iso8601(@hour)})

    entry = effective(w, "asker", "comercial")
    assert entry["level"] == "read"
    assert entry["explanation"] =~ "access grant from boss"
    assert entry["explanation"] =~ "2026-12-18T11:00:00"

    assert [%{"source" => "grant", "grantedBy" => "boss", "request" => ^id} = reason] =
             entry["reasons"]

    assert reason["until"] =~ "2026-12-18T11:00:00"

    # the preview keeps the grant on both sides: opening the role of a member changes nothing it gives,
    # and closing a sub-area takes it away there
    preview =
      ok(
        w.call.("admin", "role", %{
          "action" => "preview",
          "change" => "update_role",
          "id" => "role:director",
          "set" => [%{"area" => "ofertas", "visibility" => "invisible"}]
        })
      )

    assert Enum.any?(
             preview["losses"],
             &(&1["actorId"] == "asker" and &1["area"] == "ofertas" and &1["before"] == "read")
           )

    refute Enum.any?(preview["losses"], &(&1["area"] == "comercial"))

    ControlledClock.set(~U[2026-12-18 12:00:00.000Z])
    %{"areas" => areas} = ok(w.call.("asker", "role", %{"action" => "effective"}))
    refute Enum.any?(areas, &(&1["area"] == "comercial" and &1["visible"]))
  end

  test "AR1 AR4 the reason passes the forbidden data, and an end already past cannot be approved",
       w do
    %{"id" => id} =
      ok(ask(w, "asker", "comercial", %{"until" => DateTime.to_iso8601(@hour)}))

    ControlledClock.set(~U[2026-12-18 12:00:00.000Z])

    assert %{"ok" => false, "error" => %{"code" => "invalid_input", "message" => message}} =
             decide(w, "boss", id, "approve")

    assert message =~ "validUntil"
    approve!(w, id, %{"validUntil" => "2026-12-18T13:00:00Z"})
    assert reads?(w, "asker", "comercial")
  end

  test "AR3 the web Decidir screen lists the request without offering to decide it", w do
    %{"id" => id} = ok(ask(w, "asker", "comercial"))
    {:ok, pending} = ListPending.run(deps(w), "boss", %{kind: :access})
    assert [%{id: ^id, bulk?: false}] = pending.items
  end

  # --- AR9 ------------------------------------------------------------------------

  test "AR9 events carry ids only, never the reason, and their payloads are frozen", w do
    %{"id" => first} = ok(ask(w, "asker", "comercial"))
    decide(w, "boss", first, "reject", %{"reason" => "Zurbaran is not ours yet."})
    %{"id" => second} = ok(ask(w, "asker", "comercial"))
    approve!(w, second)
    ok(revoke(w, "boss", second))
    %{"id" => third} = ok(ask(w, "asker", "comercial"))
    approve!(w, third, %{"validUntil" => DateTime.to_iso8601(@hour)})
    ControlledClock.set(~U[2026-12-18 12:00:00.000Z])
    ExpireGrants.run(deps(w))

    events = events(w)

    for event <- events do
      refute inspect(event.data) =~ "Zurbaran"
    end

    frozen =
      for path <- Path.wildcard(Path.join(__DIR__, "../../fixtures/events/*.json")),
          into: %{} do
        fixture = path |> File.read!() |> JSON.decode!()
        {fixture["type"], Enum.sort(fixture["data"])}
      end

    assert events |> Enum.map(& &1.type) |> Enum.uniq() |> Enum.sort() ==
             frozen |> Map.keys() |> Enum.sort()

    for event <- events do
      # `via` and `viaId` (the key that acted) are on the events of every module
      keys =
        event.data
        |> Map.drop([:via, :via_id, :human])
        |> Map.keys()
        |> Enum.map(&Atom.to_string/1)

      assert Enum.sort(keys) == frozen[event.type], event.type
    end

    assert ok(w.call.("boss", "history", %{"area" => "comercial"}))["entries"]
           |> Enum.filter(&String.starts_with?(&1["stream"], "access:")) == []
  end

  test "AR9 the new permissions are on the key screen and no key holds them by itself", w do
    for permission <- ~w(knowledge.access.read knowledge.access.write) do
      assert ApiKeyProfiles.permission_label(permission) != permission

      assert permission in Application.fetch_env!(
               :tejente_accounts,
               Tejente.Accounts.Authorization
             )[
               :implicit_permissions
             ]

      assert permission in ApiKeyProfiles.all()
    end

    refute "knowledge.access.write" in ApiKeyProfiles.permissions("read", false)
    assert "knowledge.access.write" in ApiKeyProfiles.permissions("write", false)

    old = member(w.network, "vieja", :person, [], ~w(knowledge.area.read knowledge.claim.read))

    assert %{error?: true} =
             call(w.port, old, w.network, "access", %{"action" => "list"})
  end
end
