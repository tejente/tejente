defmodule TejenteWeb.Mcp.PendingTrayToolsTest do
  # SPRINT-036 (PN12–PN18): `pending` served from the prepared tray, over MCP, with the processes that keep
  # it, on Postgres, in networks of simulation made by this test (never Laura's).
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Infrastructure.PendingTrays, as: Processes
  alias Tejente.Knowledge.Pending.Application.ApplyChanges
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoNetworkStatus, Repo}
  alias TejenteWeb.{Composition, PendingTrays}
  alias TejenteWeb.Test.NoLeakWorld, as: World

  @areas [
    %{
      "id" => "projects",
      "owner" => "role:partner",
      "policy" => %{"level" => "reviewed", "defaultVisibility" => "role:partner"}
    }
  ]

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("pt"), @areas)

    # the projection of the active networks, which the poll of the processes reads (the node seeds it at start)
    :ok = EctoNetworkStatus.record(Scope.new(network), :active)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:partner"])
    }

    call = fn who, tool, args -> call(port, Map.fetch!(tokens, who), network, tool, args) end
    {:ok, call: call, network: network, tokens: tokens}
  end

  defp rid, do: unique("req")

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp items(body), do: Enum.flat_map(body["groups"], & &1["items"])
  defp pending(call, args \\ %{}), do: ok(call.("marta", "pending", args))

  # the ages move with the clock
  defp timeless(body), do: body |> JSON.encode!() |> String.replace(~r/"ageSeconds":\d+/, "")

  defp send_handoff(call, text \\ "Please look at this.") do
    ok(
      call.("pedro", "handoff", %{
        "action" => "send",
        "requestId" => rid(),
        "to" => "marta",
        "area" => "projects",
        "text" => text
      })
    )["handoffId"]
  end

  defp propose(call, text) do
    ok(
      call.("pedro", "propose", %{
        "requestId" => rid(),
        "type" => "new",
        "area" => "projects",
        "text" => text,
        "source" => %{"location" => "drive://x", "excerpt" => text}
      })
    )["claimId"]
  end

  defp stored(network) do
    %{rows: rows} =
      Repo.query!(
        "SELECT type, object_id FROM knowledge.pending_items WHERE network_id = $1 ORDER BY 1, 2",
        [network]
      )

    Enum.map(rows, fn [type, id] -> {type, id} end)
  end

  defp settled?(network) do
    %{rows: [[changes]]} =
      Repo.query!("SELECT count(*) FROM knowledge.pending_changes WHERE network_id = $1", [
        network
      ])

    %{rows: [[waiting]]} =
      Repo.query!(
        "SELECT count(*) FROM knowledge.pending_trays WHERE network_id = $1 AND NOT ready",
        [network]
      )

    changes == 0 and waiting == 0
  end

  defp wait_until(fun, left \\ 500) do
    cond do
      fun.() ->
        :ok

      left == 0 ->
        flunk("never happened")

      true ->
        Process.sleep(20)
        wait_until(fun, left - 1)
    end
  end

  # A poll wakes one process for each active network of the database, and with real connections each keeps
  # one of every repo for as long as it lives. The networks of earlier tests would take the whole pool of
  # the test and leave the process of this one without a connection, so the poll must not see them.
  defp suspend_other_networks(network) do
    for other <- EctoNetworkStatus.active_networks(Scope.new("_instance")), other != network do
      :ok = EctoNetworkStatus.record(Scope.new(other), :suspended)
    end
  end

  defp start_processes do
    start_supervised!({Processes, deps: &Composition.scheduled_deps/1, poll_ms: 200})
  end

  test "PN13 the processes keep the tray as things happen, and after a restart it is the same", %{
    call: call,
    network: network
  } do
    suspend_other_networks(network)
    start_processes()
    assert items(pending(call)) == []
    wait_until(fn -> settled?(network) end)

    handoff = send_handoff(call)
    claim = propose(call, "Zone B facades use 8 cm of mineral wool.")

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

    wait_until(fn -> settled?(network) end)
    assert {"decision", claim} in stored(network)
    assert {"handoff", handoff} in stored(network)
    assert {"work", work} in stored(network)
    full = pending(call)
    assert full["totals"]["total"] == 3

    ok(
      call.("marta", "handoff", %{"action" => "ack", "requestId" => rid(), "handoffId" => handoff})
    )

    ok(call.("marta", "decide", %{"requestId" => rid(), "ids" => [claim], "action" => "approve"}))
    wait_until(fn -> settled?(network) end)
    refute {"handoff", handoff} in stored(network)
    refute {"decision", claim} in stored(network)
    before = {stored(network), timeless(pending(call))}

    stop_supervised!(Processes)
    # written while nobody keeps the trays: it waits in the queue
    late = send_handoff(call, "Written while the process was down.")
    refute settled?(network)

    start_processes()
    wait_until(fn -> settled?(network) end)
    assert {"handoff", late} in stored(network)

    ok(call.("marta", "handoff", %{"action" => "ack", "requestId" => rid(), "handoffId" => late}))
    wait_until(fn -> settled?(network) end)
    assert {stored(network), timeless(pending(call))} == before
  end

  test "PN14 the answer from the tray is the answer from the tables", %{
    call: call,
    network: network
  } do
    send_handoff(call)
    propose(call, "Anchors are stainless steel A4.")

    ok(
      call.("pedro", "report_gap", %{
        "requestId" => rid(),
        "question" => "Which anchors resist salt air?",
        "suggestedArea" => "projects"
      })
    )

    direct = for args <- [%{}, %{"summary" => true}], do: timeless(pending(call, args))
    apply!(network)
    assert length(stored(network)) == 3
    from_tray = for args <- [%{}, %{"summary" => true}], do: timeless(pending(call, args))

    assert from_tray == direct
  end

  # the tables `pending` takes its items from
  @sources ~w(claims gaps disputes handoffs work_items documents events skills)

  @tag timeout: 300_000
  test "PN18 with thousands pending, the source tables are read only for the page", %{
    call: call,
    network: network
  } do
    seed(network, 2000)
    pending(call, %{"summary" => true})
    propose(call, "Anchors are stainless steel A4.")
    # a second key with its own thousands: the gaps of the area and the proposal
    ok(call.("pedro", "pending", %{"summary" => true}))
    apply!(network)
    assert length(stored(network)) > 6_000

    {summary, queries} = counting(fn -> pending(call, %{"summary" => true}) end)
    assert summary["totals"]["total"] == 4001
    assert source_reads(queries) == []

    {page, queries} = counting(fn -> pending(call, %{"limit" => 5}) end)
    assert page["totals"]["total"] == 4001
    assert length(items(page)) == 5

    reads = source_reads(queries)
    # one read per item of the page, each of one object: no listing
    assert length(reads) <= 15
    for sql <- reads, do: assert(sql =~ ~r/\b(id|stream) = /, sql)

    {:ok, _} = PendingTrays.rebuild(network)
    assert pending(call, %{"summary" => true})["totals"] == summary["totals"]
  end

  test "PN13 a tray that cannot be built does not wake its own process again", %{
    call: call,
    network: network
  } do
    test = self()

    broken = fn network ->
      send(test, :run)
      # no such store: every build of the tray fails, for as long as the process lives
      %{Composition.scheduled_deps(network) | claims: NoSuchStore}
    end

    log =
      capture_log(fn ->
        start_supervised!({Processes, deps: broken, poll_ms: 60_000})
        # asks for the tray, which wakes the process once
        pending(call)
        assert_receive :run, 2_000
        Process.sleep(500)
        stop_supervised!(Processes)
      end)

    assert log =~ "pending tray of"
    refute_received :run

    # it waits for the poll, or for the next change of the network, and is not served meanwhile
    %{trays: store} = Tejente.Knowledge.Infrastructure.Stores.postgres()
    assert [%{ready: false}] = store.list(Scope.new(network))
  end

  test "PN16 the operator sees the size of the trays and rebuilds them", %{
    call: call,
    network: network
  } do
    handoff = send_handoff(call)
    pending(call)
    apply!(network)

    assert %{trays: 1, waiting: 0, items: 1, lag_s: 0} =
             Enum.find(PendingTrays.overview(), &(&1.network == network))

    Repo.query!("DELETE FROM knowledge.pending_items WHERE network_id = $1", [network])
    assert {:ok, %{trays: 1}} = PendingTrays.rebuild(network)
    assert stored(network) == [{"handoff", handoff}]
    assert {:error, :unknown_network} = PendingTrays.rebuild("no-such-network")
  end

  test "PN12 a network reads none of another's trays", %{call: call, network: network} do
    send_handoff(call)
    pending(call)
    apply!(network)

    %{trays: store} = Tejente.Knowledge.Infrastructure.Stores.postgres()
    assert [_] = store.list(Scope.new(network))
    assert store.list(Scope.new("another-network")) == []
    assert store.changes(Scope.new("another-network"), 10) == []
  end

  test "NL the answers of a prepared tray change nothing with what the actor cannot read", %{
    port: port
  } do
    opts = [
      areas: ~w(publica comercial nominas direccion finanzas),
      visibility: %{
        "finanzas" => "invisible",
        "nominas" => "invisible",
        "comercial" => "discoverable"
      }
    ]

    base = %{pub: :full, com: :full, dir: :claim}

    with_hidden =
      World.build(port, [content: Map.merge(base, %{fin: :full, nom: :full})] ++ opts)

    without = World.build(port, [content: base] ++ opts)

    answers = fn w ->
      EctoNetworkStatus.record(Scope.new(w.network), :active)

      # something of the open area waits for the asker: the counts compared are not all zero
      World.ok(
        World.as(w, "boss", "handoff", %{
          "action" => "send",
          "requestId" => rid(),
          "to" => "asker",
          "area" => "publica",
          "text" => "Please look at this."
        })
      )

      keep = &String.starts_with?(&1, "pending")
      direct = World.run(w, keep)
      apply!(w.network)
      tray = World.run(w, keep)
      # the tray was built and served: the same answers as from the tables
      assert [_ | _] = stored(w.network)
      assert settled?(w.network)
      assert World.differences(ageless(direct), ageless(tray)) == []
      ageless(tray)
    end

    assert World.differences(answers.(with_hidden), answers.(without)) == []
  end

  defp ageless(answers),
    do:
      Enum.map(answers, fn {label, answer} ->
        {label, answer |> JSON.encode!() |> String.replace(~r/"ageSeconds":\d+/, "")}
      end)

  defp apply!(network) do
    {:ok, result} = ApplyChanges.run(Composition.scheduled_deps(network))
    assert result.failed == []
  end

  defp counting(fun) do
    handler = "queries-#{inspect(self())}"
    table = :ets.new(:queries, [:public, :duplicate_bag])

    :telemetry.attach(
      handler,
      [:tejente, :knowledge, :shared, :infrastructure, :repo, :query],
      fn _, _, meta, _ -> :ets.insert(table, {:sql, meta.query}) end,
      nil
    )

    result = fun.()
    :telemetry.detach(handler)
    {result, for({:sql, sql} <- :ets.tab2list(table), do: sql)}
  end

  defp source_reads(queries) do
    pattern = ~r/knowledge\.(#{Enum.join(@sources, "|")})\b/
    Enum.filter(queries, &(&1 =~ pattern))
  end

  # written straight to the stores: the tools would take minutes and hit the handoff limit (HO7)
  defp seed(network, n) do
    d = Composition.scheduled_deps(network)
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
