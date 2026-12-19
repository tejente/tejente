defmodule TejenteWeb.Mcp.DiscoverableAcceptanceTest do
  # SPRINT-034: the acceptance of the work of discoverable permissions, end to end over MCP, in a network of
  # simulation made by this test (never Laura's), with a controlled clock.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Search.Application.ListPending
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.NoLeakWorld, as: World

  defmodule ControlledClock do
    @moduledoc false
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.Clock
    @key {__MODULE__, :now}

    @impl true
    def now(_scope), do: :persistent_term.get(@key)

    def set(now), do: :persistent_term.put(@key, now)
  end

  @now ~U[2026-12-18 10:00:00Z]

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup do
    original = Application.get_env(:tejente_web, Composition)
    ControlledClock.set(@now)

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.put(original || [], :clock, ControlledClock)
    )

    on_exit(fn -> Application.put_env(:tejente_web, Composition, original || []) end)
  end

  test "SPRINT-034 finanzas says nothing, comercial is a door, access is asked, given for a time and ends",
       %{port: port} do
    w =
      World.build(port,
        areas: ~w(publica comercial finanzas),
        content: %{fin: :claim, com: :claim},
        visibility: %{"finanzas" => "invisible", "comercial" => "discoverable"}
      )

    ok = fn who, tool, args -> World.ok(World.as(w, who, tool, args)) end
    claim = w.ids["com_claim"]

    # finanzas: not even that it exists
    fin = ok.("asker", "search", %{"question" => World.question(:fin)})
    # (a door of `comercial` may show: the two claims read alike; nothing names `finanzas`)
    refute JSON.encode!(fin) =~ "finanzas"
    refute JSON.encode!(fin) =~ World.word(:fin)
    refute Enum.any?(ok.("asker", "list_areas", %{})["areas"], &(&1["id"] == "finanzas"))

    assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
             World.as(w, "asker", "access", %{
               "action" => "request",
               "requestId" => unique("ask"),
               "area" => "finanzas",
               "reason" => "I need it."
             })

    # comercial: the door, with its owner and the two ways, and no content
    com = ok.("asker", "search", %{"question" => World.question(:com)})
    assert [%{"area" => "comercial", "owner" => "role:boss"}] = com["doors"]
    assert com["guidance"] =~ "report_gap"
    assert com["guidance"] =~ "access tool"
    refute JSON.encode!(com) =~ claim
    refute JSON.encode!(com["results"]) =~ World.word(:com)

    assert %{"area" => "comercial", "assignedTo" => "role:boss"} =
             ok.("asker", "report_gap", %{
               "requestId" => unique("gap"),
               "question" => World.gap_question(:com),
               "suggestedArea" => "comercial"
             })

    # it asks with a reason; the owner sees it pending
    %{"id" => request, "state" => "pending"} =
      ok.("asker", "access", %{
        "action" => "request",
        "requestId" => unique("ask"),
        "area" => "comercial",
        "reason" => "To prepare the offer."
      })

    {:ok, pending} = ListPending.run(Composition.scheduled_deps(w.network), "boss", %{})

    assert [%{id: ^request, area: "comercial", who: "asker"}] =
             Enum.filter(pending.items, &(&1.type == :access))

    assert [%{"id" => ^request, "reason" => "To prepare the offer."}] =
             ok.("boss", "explore", %{"mode" => "to_review"})["access"]

    assert %{error?: true} = World.as(w, "asker", "get_claim", %{"id" => claim})

    # approved for an hour: the agent reads
    assert %{"results" => [%{"ok" => true}]} =
             ok.("boss", "decide", %{
               "requestId" => unique("dec"),
               "ids" => [request],
               "action" => "approve",
               "validUntil" => "2026-12-18T11:00:00Z"
             })

    assert %{"id" => ^claim} = ok.("asker", "get_claim", %{"id" => claim})
    assert ok.("asker", "search", %{"question" => World.question(:com)})["answered"]

    # at its end it does not see again
    ControlledClock.set(~U[2026-12-18 11:00:01Z])
    assert %{error?: true} = World.as(w, "asker", "get_claim", %{"id" => claim})
    again = ok.("asker", "search", %{"question" => World.question(:com)})
    refute again["answered"]
    assert [%{"area" => "comercial"}] = again["doors"]
  end
end
