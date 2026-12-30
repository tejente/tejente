defmodule Tejente.Knowledge.SchedulerSharedConfigTest do
  # PF13: the scheduled processes of one round load the configuration of a network once, and what cannot be
  # taken back is decided with the one of now. In-memory adapters; the lock of each tick is Postgres's.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Infrastructure.Scheduler.{Gate, Round, Ticker}
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Subscriptions.Application.DeliverNotices
  alias Tejente.Knowledge.Test.{InMemory, OldAccess}
  alias Tejente.Knowledge.Test.InMemory.{Env, Notifier}
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres
  @moduletag capture_log: true

  setup_all do: Postgres.real_connections()

  setup do
    w = Tejente.Knowledge.Test.Fixture.setup()
    Env.add_network(w.env, "globex", %{areas: areas(), actors: actors()})

    round = start_supervised!({Round, name: nil, clock: fn -> 0 end})
    loads = start_supervised!(%{id: :loads, start: {Agent, :start_link, [fn -> [] end]}})

    load = fn network ->
      Agent.update(loads, &[network | &1])
      InMemory.deps(w.env, network)
    end

    opts = [deps: load, handle: w.env, network_status: InMemory.NetworkStatus, round: round]
    %{w: w, round: round, loads: loads, opts: opts, load: load}
  end

  defp loaded(c), do: c.loads |> Agent.get(& &1) |> Enum.frequencies()

  test "PF13 one round of every process loads the configuration of each network once", c do
    gate = start_supervised!({Gate, slots: 3, name: nil})
    opts = Keyword.put(c.opts, :gate, gate)

    tickers =
      for process <- Scheduler.processes() do
        start_supervised!({Ticker, {process, :timer.hours(1), opts}}, id: process)
      end

    # all have joined the round before any can leave it
    :ok = :sys.suspend(gate)
    Enum.each(tickers, &send(&1, :tick))
    wait_until(fn -> Round.size(c.round) == length(tickers) end)
    :ok = :sys.resume(gate)
    Enum.each(tickers, &:sys.get_state(&1, 60_000))

    assert loaded(c) == %{"acme" => 1, "globex" => 1}
    assert Round.kept(c.round) == []
  end

  test "PF13 the process after one that changed the configuration loads it again", c do
    Round.during(c.round, fn ->
      Scheduler.tick(:expire_claims, c.opts)
      Scheduler.tick(:expire_handoffs, c.opts)
      assert loaded(c) == %{"acme" => 1, "globex" => 1}

      # nothing ended: it wrote no grant
      Scheduler.tick(:access_expiry, c.opts)
      Scheduler.tick(:work_overdue, c.opts)
      assert loaded(c) == %{"acme" => 1, "globex" => 1}

      grant(c.w)
      # it has a grant to close: it loads for itself, and the next one loads again
      Scheduler.tick(:access_expiry, c.opts)
      assert loaded(c) == %{"acme" => 2, "globex" => 1}
      Scheduler.tick(:work_overdue, c.opts)
      assert loaded(c) == %{"acme" => 3, "globex" => 1}
    end)
  end

  # a grant of `acme` that has ended and is still open
  defp grant(w) do
    d = InMemory.deps(w.env, "acme")
    now = d.clock.now(d.scope)

    request = %Tejente.Knowledge.AccessRequests.Domain.AccessRequest{
      id: "areq_1",
      area: "regulations",
      level: :read,
      requester: "eva",
      reason: "audit",
      level: :read,
      created_at: now,
      state: :approved
    }

    grant = %Tejente.Knowledge.AccessRequests.Domain.AccessGrant{
      id: "agrant_1",
      area: "regulations",
      beneficiary: "eva",
      level: :read,
      until: DateTime.add(now, -60),
      granted_by: "luis",
      granted_at: DateTime.add(now, -3600),
      request: "areq_1"
    }

    d.uow.in_area(d.scope, "regulations", fn tx ->
      :ok = d.access_requests.save_request(tx, request)
      d.access_requests.save_grant(tx, grant)
    end)
  end

  test "PF13 the network of a run that crashes is loaded again", c do
    broken = fn network ->
      deps = c.load.(network)
      if network == "acme", do: %{deps | claims: Tejente.Knowledge.Test.BrokenClaims}, else: deps
    end

    Round.during(c.round, fn ->
      opts = Keyword.put(c.opts, :deps, broken)
      assert {:error, _} = Scheduler.tick(:expire_claims, opts).networks["acme"]
      Scheduler.tick(:expire_handoffs, opts)
      assert loaded(c) == %{"acme" => 2, "globex" => 1}
    end)
  end

  test "PF13 a notice is not dropped for what a shared configuration does not know yet", c do
    d = c.w.d
    claim = active_claim(c.w, area: "regulations", text: "The limit of zone B is 0.41.")

    d.uow.in_area(d.scope, "regulations", fn tx ->
      d.outbox.enqueue(tx, %{
        id: "notice_new",
        recipient: "pedro",
        event: %{id: "event_new", type: "ClaimPublished", stream: "claim:#{claim}"},
        summary: "Published.",
        about: claim,
        enqueued_at: d.clock.now(d.scope)
      })
    end)

    assert {:ok, %{delivered: delivered}} = DeliverNotices.run(OldAccess.shared(d))
    assert delivered >= 1
    assert Enum.any?(Notifier.deliveries(c.w.env), &(&1.recipient == "pedro"))
  end

  test "PF13 deps that were not shared are the ones of now", c do
    assert Deps.current(c.w.d) == c.w.d
  end

  defp wait_until(fun, left \\ 500) do
    cond do
      fun.() ->
        :ok

      left == 0 ->
        flunk("never happened")

      true ->
        receive after: (10 -> wait_until(fun, left - 1))
    end
  end
end
