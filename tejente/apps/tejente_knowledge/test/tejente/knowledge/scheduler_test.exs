defmodule Tejente.Knowledge.SchedulerTest do
  # ADR-033 (TN11): the five periodic processes run once per active network, one node at a time,
  # and a failing network never stops the others. Ticks are called directly: no timers.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.InMemory
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env, Notifier}
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  @zone_b "CTE DB-HE: maximum transmittance in zone B is 0.41."

  setup_all do: Postgres.real_connections()

  # makes the tick itself raise, not one of its tasks
  defmodule BrokenStatus do
    def active_networks(_scope), do: raise("no network list")
  end

  setup do
    w = Tejente.Knowledge.Test.Fixture.setup()

    for id <- ["globex", "initech"] do
      Env.add_network(w.env, id, %{areas: areas(), actors: actors()})
    end

    %{w: w}
  end

  defp record(w, network, status),
    do: w |> deps_of(network) |> then(&(:ok = &1.network_status.record(&1.scope, status)))

  defp deps_of(w, id), do: InMemory.deps(w.env, id)

  defp tick(w, process, opts \\ []) do
    defaults = [
      handle: w.env,
      deps: &deps_of(w, &1),
      network_status: InMemory.NetworkStatus
    ]

    Scheduler.tick(process, Keyword.merge(defaults, opts))
  end

  defp overdue_claim(w, network) do
    d = deps_of(w, network)
    active_claim(%{d: d}, area: "regulations", text: @zone_b)
  end

  # another node: a transaction that keeps the lock until told to release
  defp hold_lock(parent, key) do
    Task.async(fn ->
      Repo.transaction(fn ->
        Repo.query!("SELECT pg_advisory_xact_lock($1::bigint)", [key])
        send(parent, :locked)
        receive do: (:release -> :ok)
      end)
    end)
  end

  defp advisory_locks(key) do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND classid = 0 AND objid = $1 " <>
          "AND database = (SELECT oid FROM pg_database WHERE datname = current_database())",
        [key]
      )

    count
  end

  defp state(w, network, id),
    do: w |> deps_of(network) |> then(& &1.claims.get(&1.scope, id)) |> Map.fetch!(:state)

  test "TN11 a process runs once per active network and a suspended one gets no run", %{w: w} do
    ids =
      for network <- ["acme", "globex", "initech"],
          into: %{},
          do: {network, overdue_claim(w, network)}

    record(w, "initech", :suspended)
    Clock.advance_days(w.env, 200)

    result = tick(w, :expire_claims)

    assert result.status == :ran
    assert result.networks |> Map.keys() |> Enum.sort() == ["acme", "globex"]
    assert state(w, "acme", ids["acme"]) == :expired
    assert state(w, "globex", ids["globex"]) == :expired
    assert state(w, "initech", ids["initech"]) == :active
  end

  test "TN11 a network that resumes is run again, one that is deleted never", %{w: w} do
    id = overdue_claim(w, "initech")
    record(w, "initech", :suspended)
    Clock.advance_days(w.env, 200)
    assert tick(w, :expire_claims).networks |> Map.keys() |> Enum.sort() == ["acme", "globex"]

    record(w, "initech", :active)

    assert tick(w, :expire_claims).networks |> Map.keys() |> Enum.sort() == [
             "acme",
             "globex",
             "initech"
           ]

    assert state(w, "initech", id) == :expired

    record(w, "initech", :deleted)
    assert tick(w, :expire_claims).networks |> Map.keys() |> Enum.sort() == ["acme", "globex"]
  end

  test "TN11 a failing network does not stop the scheduled runs of the others", %{w: w} do
    ids = for network <- ["acme", "globex"], into: %{}, do: {network, overdue_claim(w, network)}
    Clock.advance_days(w.env, 200)

    boom = fn
      "acme" -> %{deps_of(w, "acme") | claims: Tejente.Knowledge.Test.BrokenClaims}
      id -> deps_of(w, id)
    end

    result =
      Scheduler.tick(:expire_claims,
        handle: w.env,
        deps: boom,
        network_status: InMemory.NetworkStatus
      )

    assert {:error, {:crashed, _}} = result.networks["acme"]
    assert {:ok, %{expired: [_]}} = result.networks["globex"]
    assert state(w, "globex", ids["globex"]) == :expired
    assert state(w, "acme", ids["acme"]) == :active
  end

  test "TN11 a node that does not get the lock of the process skips the tick", %{w: w} do
    parent = self()

    holder = hold_lock(parent, Scheduler.lock_key(:expire_claims))

    assert_receive :locked
    id = overdue_claim(w, "acme")
    Clock.advance_days(w.env, 200)

    assert tick(w, :expire_claims) == %{status: :locked, networks: %{}}
    assert state(w, "acme", id) == :active
    # another process is not blocked by it
    assert tick(w, :escalate_disputes).status == :ran

    send(holder.pid, :release)
    Task.await(holder)
    assert tick(w, :expire_claims).status == :ran
    assert state(w, "acme", id) == :expired
  end

  test "TN11 the lock is held while the tick runs and released when it ends", %{w: w} do
    parent = self()
    key = Scheduler.lock_key(:expire_claims)

    deps = fn network ->
      send(parent, {:held, network, advisory_locks(key)})
      deps_of(w, network)
    end

    assert %{status: :ran} =
             Scheduler.tick(:expire_claims,
               handle: w.env,
               deps: deps,
               network_status: InMemory.NetworkStatus
             )

    assert_received {:held, "acme", 1}
    assert advisory_locks(key) == 0
  end

  test "TN11 a tick that raises leaves no lock behind", %{w: w} do
    assert_raise RuntimeError, "no network list", fn ->
      tick(w, :expire_claims, network_status: BrokenStatus)
    end

    assert advisory_locks(Scheduler.lock_key(:expire_claims)) == 0
    assert tick(w, :expire_claims).status == :ran
  end

  test "TN11 a delivery that crashes leaves the notice pending and it is delivered once", %{w: w} do
    d = deps_of(w, "acme")

    wool =
      active_claim(%{d: d}, area: "building-solutions", text: "Ventilated facade, 8 cm wool.")

    {:ok, _} =
      Tejente.Knowledge.Disputes.Application.Dispute.run(d, "pedro", %{
        request_id: req(),
        id: wool,
        type: :doubtful,
        reason: "6 cm on site."
      })

    crashing = fn _network -> %{d | notifier: Tejente.Knowledge.Test.CrashingNotifier} end

    crashed =
      Scheduler.tick(:deliver_notices,
        handle: w.env,
        deps: crashing,
        network_status: InMemory.NetworkStatus
      )

    assert {:error, {:crashed, _}} = crashed.networks["acme"]
    assert Notifier.to(w.env, "role:site-manager") == []

    assert {:ok, %{delivered: delivered}} = tick(w, :deliver_notices).networks["acme"]
    assert delivered > 0
    assert length(Notifier.to(w.env, "role:site-manager")) == 1

    assert {:ok, %{delivered: 0}} = tick(w, :deliver_notices).networks["acme"]
    assert length(Notifier.to(w.env, "role:site-manager")) == 1
  end

  test "TN11 every run emits a telemetry span with its process and network", %{w: w} do
    record(w, "initech", :suspended)
    ref = make_ref()
    parent = self()

    :telemetry.attach(
      "scheduler-#{inspect(ref)}",
      [:knowledge, :scheduler, :run, :stop],
      fn _event, _measurements, meta, _config ->
        send(parent, {:run, meta.process, meta.network})
      end,
      nil
    )

    tick(w, :purge_subscriptions)
    :telemetry.detach("scheduler-#{inspect(ref)}")

    assert_receive {:run, :purge_subscriptions, "acme"}
    assert_receive {:run, :purge_subscriptions, "globex"}
    refute_receive {:run, :purge_subscriptions, "initech"}
  end

  test "WF27 the sweep of late cases is one process, run once per network", %{w: w} do
    assert :case_overdue in Scheduler.processes()
    assert %{status: :ran, networks: networks} = tick(w, :case_overdue)
    assert Enum.all?(Map.values(networks), &match?({:ok, %{late: [], reopened: []}}, &1))
    assert map_size(networks) == 3
  end

  test "TN11 an interval of 0 turns a process off" do
    config = [deliver_notices: [interval: 5_000], expire_claims: [interval: 0], run_imports: []]
    assert Scheduler.enabled(config) == [deliver_notices: 5_000]
  end
end
