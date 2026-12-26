defmodule TejenteWeb.Mcp.WebhooksTwoServersTest do
  # MC26-MC29 (ADR-112): MCP webhooks with two servers on one database. This VM is one server; the other is a
  # VM of its own (`Instance`). The receiver is here, on 127.0.0.1. The rounds are run by hand (`renew_ms`
  # of an hour) unless a test says other times, so nothing depends on the speed of the machine.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Phantom.Event.Webhook.Delivery
  alias Tejente.Knowledge.Infrastructure.EventSubscriptions
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias TejenteWeb.Mcp.Deliveries
  alias TejenteWeb.Test.Instance
  alias TejenteWeb.Test.KeyHelpers

  @moduletag timeout: 180_000

  @areas [%{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}]
  # rounds only when the test says; the lease and the deadline far enough not to matter
  @by_hand [lease_ms: 120_000, renew_ms: 3_600_000, stop_ms: 100_000]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    Repo.query!("DELETE FROM knowledge.event_subscriptions", [])
    before = Application.get_env(:tejente_web, Deliveries)
    forget_verifications()

    on_exit(fn ->
      stop_webhook_deliveries()
      forget_verifications()

      if before,
        do: Application.put_env(:tejente_web, Deliveries, before),
        else: Application.delete_env(:tejente_web, Deliveries)
    end)

    other = Instance.start([])
    on_exit(fn -> Instance.stop(other) end)

    network = create_network(unique("w"), @areas)

    {:ok,
     network: network,
     marta: member(network, "marta", :person, ["role:partner"]),
     pedro: member(network, "pedro"),
     url: start_receiver(self()),
     one: port,
     two: other.port,
     other: other}
  end

  # The library allows 10 verifications a minute to one host, and every receiver here is 127.0.0.1: without
  # this a quick run is refused, and so could be the tests that follow.
  defp forget_verifications,
    do: :ets.match_delete(Phantom.Event.Webhook.Verified, {{:host, :_, :_}, :_, :_})

  # -- two servers ------------------------------------------------------------------

  defp boot(server, times \\ @by_hand)

  defp boot(:here, times) do
    Application.put_env(:tejente_web, Deliveries, times)
    start_supervised!(Deliveries)
  end

  defp boot(%{peer: peer}, times) do
    :ok = there(peer, Application, :put_env, [:tejente_web, Deliveries, times])
    {:ok, _} = there(peer, Supervisor, :start_child, [TejenteWeb.Supervisor, Deliveries])
  end

  defp there(peer, module, function, args), do: :peer.call(peer, module, function, args, 60_000)

  defp tick(:here), do: :ok = Deliveries.sync()
  defp tick(%{peer: peer}), do: :ok = there(peer, Deliveries, :sync, [])

  defp delivering(:here),
    do: DynamicSupervisor.count_children(Phantom.Event.Supervisor).active

  defp delivering(%{peer: peer}),
    do: there(peer, DynamicSupervisor, :count_children, [Phantom.Event.Supervisor]).active

  # as if every server had stopped in order: no delivery and no holder
  defp as_stored do
    stop_webhook_deliveries()

    Repo.query!(
      "UPDATE knowledge.event_subscriptions SET owner = NULL, lease_until = NULL",
      []
    )
  end

  defp lease_ends, do: Repo.query!("UPDATE knowledge.event_subscriptions SET lease_until = now()")

  # -- requests ---------------------------------------------------------------------

  defp secret, do: "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))

  defp events_call(port, w, method, params) do
    %{message: message} =
      rpc(port, w.pedro, w.network, method, params, %{"mcp-name" => "knowledge.change"})

    message
  end

  defp subscribe(w, port, secret, opts \\ []) do
    params = %{
      "name" => "knowledge.change",
      "arguments" => opts[:args] || %{"area" => "projects"},
      "delivery" => %{"mode" => "webhook", "url" => opts[:url] || w.url, "secret" => secret}
    }

    params = if ttl = opts[:ttl], do: Map.put(params, "ttlMs", ttl), else: params
    assert %{"result" => result} = events_call(port, w, "events/subscribe", params)
    result
  end

  defp unsubscribe(w, port, token \\ nil) do
    params = %{
      "name" => "knowledge.change",
      "arguments" => %{"area" => "projects"},
      "delivery" => %{"mode" => "webhook", "url" => w.url}
    }

    assert %{"result" => _} =
             events_call(port, %{w | pedro: token || w.pedro}, "events/unsubscribe", params)
  end

  defp publish(w, text) do
    args = %{
      "requestId" => unique("req"),
      "type" => "new",
      "area" => "projects",
      "text" => text,
      "source" => %{"location" => "drive://a", "excerpt" => text}
    }

    call(w.one, w.marta, w.network, "propose", args).body["claimId"]
  end

  # the next post that is not a verification: `{claim, eventId, body, headers}`
  defp next_post(timeout \\ 10_000) do
    receive do
      {:post, body, headers} ->
        case JSON.decode!(body) do
          %{"type" => "verification"} ->
            next_post(timeout)

          decoded ->
            {decoded["data"]["claim"] || decoded["type"], decoded["eventId"], body, headers}
        end
    after
      timeout -> :none
    end
  end

  # nothing more for long enough for several polls (200 ms) of any delivery
  defp assert_quiet, do: assert(next_post(1_500) == :none)

  defp signed_with?({_, _, body, headers}, secret),
    do:
      signed?(
        secret,
        headers["webhook-id"],
        headers["webhook-timestamp"],
        body,
        headers["webhook-signature"]
      )

  defp stored(id) do
    {:ok, row} = EventSubscriptions.fetch(id)
    row
  end

  defp eventually(fun, left \\ 500) do
    cond do
      value = fun.() ->
        value

      left == 0 ->
        flunk("never happened")

      true ->
        Process.sleep(20)
        eventually(fun, left - 1)
    end
  end

  # the event is acknowledged and its cursor saved
  defp delivered(w, id, claim) do
    cursor = stored(id).cursor
    published = publish(w, claim)
    assert {^published, _, _, _} = next_post()
    eventually(fn -> stored(id).cursor != cursor end)
    published
  end

  # -- many subscriptions, and starts that are slow ----------------------------------

  # `sub` and copies of it until there are `count`, as stored by servers that stopped; the ids in the order a
  # round reads them
  defp copies(sub, count) do
    row = stored(sub)
    ids = for n <- 1..(count - 1), do: "#{sub}-#{n}"
    Enum.each(ids, &EventSubscriptions.put(%{row | id: &1}, "gone", 1_000))
    as_stored()
    Enum.sort([sub | ids])
  end

  defp boot_here(extra), do: boot(:here, Keyword.merge(@by_hand, extra))

  # a start that waits, saying who it is, until it is told to go on
  defp held_start do
    test = self()

    fn id ->
      send(test, {:held, id, self()})

      receive do
        :go -> :ok
      end
    end
  end

  # `fun` for the first start of `id` only; every other start goes on
  defp first_start_of(id, fun) do
    once = :atomics.new(1, [])

    fn started ->
      if started == id and :atomics.add_get(once, 1, 1) == 1, do: fun.(started)
    end
  end

  defp running,
    do: for({_, pid, _, _} <- DynamicSupervisor.which_children(Phantom.Event.Supervisor), do: pid)

  defp starts(seen \\ 0) do
    receive do
      {:starting, _} -> starts(seen + 1)
    after
      0 -> seen
    end
  end

  defp generation(id) do
    %{rows: [[generation]]} =
      Repo.query!("SELECT generation FROM knowledge.event_subscriptions WHERE id = $1", [id])

    generation
  end

  # how long the longest lease has left, by the clock of the database
  defp lease_left do
    %{rows: [[ms]]} =
      Repo.query!(
        "SELECT (max(extract(epoch FROM lease_until - now())) * 1000)::float FROM knowledge.event_subscriptions"
      )

    ms
  end

  # The database drops the writes of a refresh (those that change the expiry and take nothing), as if they
  # came from a server that had just lost the row. `:once` drops the first one only.
  defp lose_refreshes(times) do
    once = if times == :once, do: "AND nextval('knowledge.test_lost') = 1", else: ""

    Repo.query!("CREATE SEQUENCE IF NOT EXISTS knowledge.test_lost")

    Repo.query!("""
    CREATE OR REPLACE FUNCTION knowledge.test_lose() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF NEW.refresh_before IS DISTINCT FROM OLD.refresh_before AND NEW.generation = OLD.generation #{once}
      THEN RETURN NULL; END IF;
      RETURN NEW;
    END $$
    """)

    Repo.query!("""
    CREATE TRIGGER test_lose BEFORE UPDATE ON knowledge.event_subscriptions
    FOR EACH ROW EXECUTE FUNCTION knowledge.test_lose()
    """)

    on_exit(fn ->
      Repo.query!("DROP TRIGGER IF EXISTS test_lose ON knowledge.event_subscriptions")
      Repo.query!("DROP FUNCTION IF EXISTS knowledge.test_lose()")
      Repo.query!("DROP SEQUENCE IF EXISTS knowledge.test_lost")
    end)
  end

  defp expire(id) do
    Repo.query!(
      "UPDATE knowledge.event_subscriptions SET refresh_before = now() - interval '1 second' " <>
        "WHERE id = $1",
      [id]
    )
  end

  defp holder(id) do
    %{rows: [[owner]]} =
      Repo.query!("SELECT owner FROM knowledge.event_subscriptions WHERE id = $1", [id])

    owner
  end

  # booted with the first start of `id` failing, once that start is over
  defp boot_failing_first(id) do
    test = self()

    boot_here(
      on_start:
        first_start_of(id, fn _ ->
          send(test, :failing)
          raise "the first start fails"
        end)
    )

    assert_receive :failing, 10_000
    eventually(fn -> :sys.get_state(Deliveries).starting == %{} end)
  end

  # The database holds back, `seconds` each, the statements of `operation` that contain `part`; with `:once`
  # only the first of them.
  defp hold_back(operation, part, seconds, times \\ :always) do
    once = if times == :once, do: "AND nextval('knowledge.test_held') = 1", else: ""

    on_exit(fn ->
      Repo.query!("DROP TRIGGER IF EXISTS test_hold ON knowledge.event_subscriptions")
      Repo.query!("DROP FUNCTION IF EXISTS knowledge.test_hold()")
      Repo.query!("DROP SEQUENCE IF EXISTS knowledge.test_held")
    end)

    Repo.query!("CREATE SEQUENCE IF NOT EXISTS knowledge.test_held")

    Repo.query!("""
    CREATE OR REPLACE FUNCTION knowledge.test_hold() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF position($q$#{part}$q$ in current_query()) > 0 #{once} THEN PERFORM pg_sleep(#{seconds}); END IF;
      RETURN NULL;
    END $$
    """)

    Repo.query!("""
    CREATE TRIGGER test_hold BEFORE #{operation} ON knowledge.event_subscriptions
    FOR EACH STATEMENT EXECUTE FUNCTION knowledge.test_hold()
    """)
  end

  # a round that runs while the test does something else, started a moment before
  defp crossing_round do
    round = Task.async(fn -> tick(:here) end)
    Process.sleep(500)
    round
  end

  # -- the tests --------------------------------------------------------------------

  test "MC26 two servers start with a stored subscription and an event is posted once", w do
    subscribe(w, w.one, secret())
    as_stored()
    boot(:here)
    boot(w.other)
    tick(:here)
    tick(w.other)

    id = publish(w, "A minute of the site visit.")
    assert {^id, _, _, _} = next_post()
    assert_quiet()
    assert delivering(:here) + delivering(w.other) == 1
  end

  test "MC26 two servers that claim at once take each subscription once", w do
    for n <- 1..5, do: subscribe(w, w.one, secret(), url: w.url <> "?n=#{n}")
    as_stored()
    boot(:here)
    boot(w.other)
    as_stored()

    task = Task.async(fn -> tick(w.other) end)
    tick(:here)
    Task.await(task, 60_000)
    tick(:here)
    tick(w.other)

    assert delivering(:here) + delivering(w.other) == 5
    id = publish(w, "The permit was filed.")
    for _ <- 1..5, do: assert({^id, _, _, _} = next_post())
    assert_quiet()
  end

  test "MC27 unsubscribing on the server that does not deliver stops it for good", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    boot(:here)
    boot(w.other)
    delivered(w, sub, "Before unsubscribing.")

    unsubscribe(w, w.two)

    publish(w, "After unsubscribing.")
    assert_quiet()

    # a late save of the server that had it does not bring the row back
    pid = Delivery.whereis(sub)
    assert is_pid(pid)
    assert {:ok, _} = Delivery.refresh(pid, secret(), nil)
    tick(:here)
    tick(w.other)
    assert EventSubscriptions.fetch(sub) == :error
    assert delivering(:here) + delivering(w.other) == 0
  end

  test "MC27 an unsubscribe of another member touches nothing", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    boot(:here)
    boot(w.other)

    unsubscribe(w, w.two, w.marta)

    assert {:ok, _} = EventSubscriptions.fetch(sub)
    delivered(w, sub, "Still followed.")
  end

  test "MC27 a new secret and expiry given to the other server are the ones used and kept", w do
    old = secret()
    new = secret()
    %{"id" => sub} = subscribe(w, w.one, old)
    boot(:here)
    boot(w.other)
    delivered(w, sub, "Before the new secret.")

    day = stored(sub).refresh_before
    %{"refreshBefore" => hour} = subscribe(w, w.two, new, ttl: to_timeout(hour: 1))

    id = publish(w, "After the new secret.")
    assert {^id, _, _, _} = post = next_post()
    assert signed_with?(post, new)
    # the grace of the old one
    assert signed_with?(post, old)
    assert_quiet()

    tick(:here)
    tick(w.other)
    assert stored(sub).secret == new
    assert DateTime.to_iso8601(stored(sub).refresh_before) =~ String.slice(hour, 0, 19)
    assert DateTime.before?(stored(sub).refresh_before, day)
    assert delivering(:here) == 0 and delivering(w.other) == 1
  end

  test "MC27 a refresh on another server goes on from the saved cursor", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    delivered(w, sub, "Already received.")
    stop_webhook_deliveries()
    first = publish(w, "Published while nobody delivered.")
    saved = stored(sub).cursor

    assert %{"cursor" => ^saved} = subscribe(w, w.two, secret())

    assert {^first, _, _, _} = next_post()
    assert_quiet()
  end

  test "MC28 when the delivering server dies the other goes on from the saved cursor", w do
    boot(:here)
    boot(w.other)
    %{"id" => sub} = subscribe(w, w.two, secret())
    delivered(w, sub, "Received before the death.")

    Instance.kill(w.other)
    missed = publish(w, "Published after the death.")
    # its lease is still good
    tick(:here)
    assert_quiet()

    lease_ends()
    tick(:here)
    assert {^missed, _, _, _} = next_post()
    assert_quiet()
  end

  test "MC28 a dead server is taken over in time without anybody doing anything", w do
    times = [lease_ms: 4_000, renew_ms: 200, stop_ms: 3_000]
    boot(w.other, times)
    %{"id" => sub} = subscribe(w, w.two, secret())
    delivered(w, sub, "Received before the death.")
    boot(:here, times)

    Instance.kill(w.other)

    # the lease it left ends within its length; a round after that takes the row (the manual test above)
    assert lease_left() <= 4_000
    missed = publish(w, "Published after the death.")

    # lease and one round, 4.2 s; the rest is room for a busy machine
    assert {^missed, _, _, _} = next_post(30_000)
    assert_quiet()
  end

  test "MC28 a server that stops in order releases its subscriptions at once", w do
    boot(:here)
    boot(w.other)
    %{"id" => sub} = subscribe(w, w.two, secret())
    delivered(w, sub, "Received before the stop.")

    :ok = there(w.other.peer, Supervisor, :terminate_child, [TejenteWeb.Supervisor, Deliveries])
    next = publish(w, "Published after the stop.")
    tick(:here)

    assert {^next, _, _, _} = next_post()
    assert_quiet()
  end

  test "MC28 a late write of the server that lost a subscription changes nothing", w do
    boot(:here)
    boot(w.other)
    %{"id" => sub} = subscribe(w, w.two, secret())
    newer = secret()
    subscribe(w, w.one, newer)
    stale = there(w.other.peer, Delivery, :whereis, [sub])
    assert is_pid(stale)

    # the old process saves its subscription and then ends it, as at its expiry
    assert {:ok, _} = there(w.other.peer, Delivery, :refresh, [stale, secret(), nil])
    id = publish(w, "Read by the one that holds it.")
    assert {^id, _, _, _} = post = next_post()
    assert signed_with?(post, newer)
    assert_quiet()

    there(w.other.peer, Kernel, :send, [stale, :expire])
    eventually(fn -> there(w.other.peer, Delivery, :whereis, [sub]) == nil end)

    assert stored(sub).secret == newer
    assert stored(sub).refresh_before
  end

  test "MC28 a round removes the expired subscription nobody delivers", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    as_stored()

    Repo.query!(
      "UPDATE knowledge.event_subscriptions SET refresh_before = now() - interval '1 second'"
    )

    boot(:here)
    tick(:here)

    assert EventSubscriptions.fetch(sub) == :error
  end

  test "MC29 a server without the database stops before its lease ends and then goes on", w do
    boot(w.other, lease_ms: 20_000, renew_ms: 200, stop_ms: 1_500)
    claim = publish(w, "The claim that is followed.")
    subscribe(w, w.two, secret(), args: %{"claim" => claim}, url: w.url <> "?claim")
    %{"id" => sub} = subscribe(w, w.two, secret())
    delivered(w, sub, "Received before the failure.")

    repo = [Tejente.Knowledge.Supervisor, Repo]
    :ok = there(w.other.peer, Supervisor, :terminate_child, repo)

    eventually(fn -> delivering(w.other) == 0 end)
    # stopped while nobody else could take it
    %{rows: rows} = Repo.query!("SELECT lease_until > now() FROM knowledge.event_subscriptions")
    assert rows == [[true], [true]]
    missed = publish(w, "Published during the failure.")
    # neither the event nor a `terminated`
    assert_quiet()

    {:ok, _} = there(w.other.peer, Supervisor, :restart_child, repo)

    assert {^missed, _, _, _} = next_post(30_000)
    assert_quiet()
    %{rows: [[count]]} = Repo.query!("SELECT count(*) FROM knowledge.event_subscriptions")
    assert count == 2
  end

  test "MC28 starts that take longer than the deadline stop nothing, and each is made once", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    copies(sub, 6)
    test = self()

    boot_here(
      lease_ms: 60_000,
      renew_ms: 200,
      stop_ms: 1_500,
      start_concurrency: 1,
      on_start: fn id ->
        send(test, {:starting, id})
        Process.sleep(500)
      end
    )

    eventually(fn -> length(running()) == 6 end)
    pids = Enum.sort(running())
    Process.sleep(2_000)

    assert Enum.sort(running()) == pids
    assert starts() == 6
  end

  test "MC28 a start that does not end holds up no other, and another server gets it", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    [first | _] = copies(sub, 3)

    boot_here(
      renew_ms: 200,
      start_concurrency: 2,
      start_timeout_ms: 1_000,
      on_start: fn id -> if id == first, do: Process.sleep(:infinity) end
    )

    eventually(fn -> delivering(:here) == 2 end)
    boot(w.other)

    eventually(fn ->
      tick(w.other)
      delivering(w.other) == 1
    end)

    assert delivering(:here) == 2
  end

  test "MC28 a start that dies is made again, and only once", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    [first | _] = copies(sub, 3)

    boot_here(
      renew_ms: 200,
      on_start: first_start_of(first, fn _ -> Process.exit(self(), :kill) end)
    )

    eventually(fn -> delivering(:here) == 3 end)
    id = publish(w, "Posted once by each.")
    for _ <- 1..3, do: assert({^id, _, _, _} = next_post())
    assert_quiet()
  end

  test "MC28 a coordinator that dies takes its starts with it and leaves no delivery twice", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    [_, _, last] = copies(sub, 3)
    test = self()

    boot_here(
      renew_ms: 200,
      on_start:
        first_start_of(last, fn id ->
          send(test, {:held, id, self()})
          Process.sleep(:infinity)
        end)
    )

    assert_receive {:held, _, starter}, 10_000
    eventually(fn -> delivering(:here) == 2 end)
    running = running()
    ref = Process.monitor(starter)

    Process.exit(Process.whereis(Deliveries), :kill)

    assert_receive {:DOWN, ^ref, _, _, _}, 5_000
    eventually(fn -> delivering(:here) == 3 end)
    assert Enum.all?(running, &(&1 in running()))
    id = publish(w, "Posted once by each after the restart.")
    for _ <- 1..3, do: assert({^id, _, _, _} = next_post())
    assert_quiet()
  end

  test "MC27 a subscription unsubscribed while it starts is not delivered", w do
    subscribe(w, w.one, secret())
    as_stored()
    boot_here(on_start: held_start())
    assert_receive {:held, _, starter}, 10_000

    unsubscribe(w, w.one)
    ref = Process.monitor(starter)
    send(starter, :go)
    assert_receive {:DOWN, ^ref, _, _, _}, 10_000

    assert delivering(:here) == 0
    publish(w, "Nobody follows it.")
    assert_quiet()
  end

  test "MC28 a subscription taken by another server while it starts is not delivered here", w do
    subscribe(w, w.one, secret())
    as_stored()
    boot_here(on_start: held_start())
    assert_receive {:held, _, starter}, 10_000
    boot(w.other)

    subscribe(w, w.two, secret())
    ref = Process.monitor(starter)
    send(starter, :go)
    assert_receive {:DOWN, ^ref, _, _, _}, 10_000

    assert delivering(:here) == 0
    assert delivering(w.other) == 1
  end

  test "MC29 a deadline that passes while a subscription starts leaves no start and no delivery",
       w do
    subscribe(w, w.one, secret())
    as_stored()
    boot_here(stop_ms: 1_500, on_start: held_start())
    assert_receive {:held, _, starter}, 10_000
    ref = Process.monitor(starter)

    assert_receive {:DOWN, ^ref, _, _, :killed}, 10_000
    assert delivering(:here) == 0
  end

  # Stand-ins: with real connections every real delivery keeps one of the pool, so a hundred do not fit.
  defp silent_delivery(row) do
    test = self()

    pid =
      spawn(fn ->
        Deliveries.started(%{
          id: row.id,
          network: row.network_id,
          owner: Deliveries.owner(),
          generation: 1
        })

        send(test, :registered)
        Process.sleep(:infinity)
      end)

    assert_receive :registered
    pid
  end

  test "MC28 an orderly stop with many deliveries that do not answer releases every row", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    row = stored(sub)
    stop_webhook_deliveries()

    silent =
      for n <- 1..101 do
        copy = %{row | id: "#{sub}-#{n}"}
        EventSubscriptions.put(copy, Deliveries.owner(), 120_000)
        silent_delivery(copy)
      end

    EventSubscriptions.delete(sub)
    on_exit(fn -> Enum.each(silent, &Process.exit(&1, :kill)) end)
    boot_here([])
    tick(:here)

    stop_supervised!(Deliveries)

    %{rows: [[held]]} =
      Repo.query!("SELECT count(*) FROM knowledge.event_subscriptions WHERE owner IS NOT NULL")

    assert held == 0
    refute Enum.any?(silent, &Process.alive?/1)
  end

  test "MC27 a refresh whose writes are lost is refused, never answered as done", w do
    old = secret()
    %{"id" => sub} = subscribe(w, w.one, old)
    lose_refreshes(:always)

    params = %{
      "name" => "knowledge.change",
      "arguments" => %{"area" => "projects"},
      "ttlMs" => to_timeout(hour: 1),
      "delivery" => %{"mode" => "webhook", "url" => w.url, "secret" => secret()}
    }

    assert %{"error" => %{"code" => -32_603}} =
             events_call(w.one, w, "events/subscribe", params)

    assert stored(sub).secret == old
  end

  test "MC27 a refresh whose first write is lost is made again", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    lose_refreshes(:once)
    new = secret()

    subscribe(w, w.one, new, ttl: to_timeout(hour: 1))

    assert stored(sub).secret == new
  end

  test "MC30 a subscribe that crosses the release of its row keeps its delivery", w do
    key = secret()
    %{"id" => sub} = subscribe(w, w.one, key)
    as_stored()
    boot_failing_first(sub)
    hold_back("UPDATE", "SET owner = NULL, lease_until = NULL", 2)

    round = crossing_round()
    subscribe(w, w.one, key)
    Task.await(round, 60_000)

    # no other round
    id = publish(w, "Published after the subscribe.")
    assert {^id, _, _, _} = next_post()
    assert_quiet()
    assert delivering(:here) == 1
    assert holder(sub) == Deliveries.owner()
  end

  test "MC30 a row with a request under way is not released", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    as_stored()
    boot_failing_first(sub)

    {:ok, _} = Registry.register(TejenteWeb.Mcp.DeliveryRegistry, {:requesting, sub}, nil)
    tick(:here)
    assert holder(sub) == Deliveries.owner()

    Registry.unregister(TejenteWeb.Mcp.DeliveryRegistry, {:requesting, sub})
    tick(:here)
    assert holder(sub) == nil
  end

  test "MC30 a subscribe clears the backoff of its row", w do
    key = secret()
    %{"id" => sub} = subscribe(w, w.one, key)
    as_stored()
    boot_failing_first(sub)

    subscribe(w, w.one, key)
    stop_webhook_deliveries()
    # the next round, which would have skipped it
    tick(:here)

    assert delivering(:here) == 1
    id = publish(w, "Delivered again at once.")
    assert {^id, _, _, _} = next_post()
  end

  test "MC30 a round does not remove the subscription made again after it read it as expired",
       w do
    subs =
      for n <- 1..2, into: %{} do
        url = w.url <> "?n=#{n}"
        {subscribe(w, w.one, secret(), url: url)["id"], url}
      end

    boot_here([])
    tick(:here)
    stop_webhook_deliveries()
    Enum.each(Map.keys(subs), &expire/1)
    # the round removes them in the order of their ids
    [_first, second] = Enum.sort(Map.keys(subs))
    hold_back("DELETE", "DELETE FROM knowledge.event_subscriptions", 2, :once)

    round = crossing_round()
    subscribe(w, w.one, secret(), url: subs[second])
    Task.await(round, 60_000)

    assert {:ok, _} = EventSubscriptions.fetch(second)
    id = publish(w, "Followed by the new one.")
    assert {^id, _, _, _} = next_post()
    assert_quiet()
  end

  test "MC31 an expired subscription whose row is still held is never started", w do
    %{"id" => sub} = subscribe(w, w.one, secret())
    boot_here([])
    tick(:here)
    delivered(w, sub, "Received before the expiry.")
    stop_webhook_deliveries()
    publish(w, "Pending at the expiry.")
    expire(sub)
    hold_back("DELETE", "DELETE FROM knowledge.event_subscriptions", 1)

    tick(:here)

    assert_quiet()
    assert EventSubscriptions.fetch(sub) == :error
    assert delivering(:here) == 0
  end

  test "MC31 a subscription that expires while it waits for its start is not started", w do
    subs =
      for n <- 1..2, do: subscribe(w, w.one, secret(), url: w.url <> "?n=#{n}")["id"]

    [first, second] = Enum.sort(subs)
    as_stored()
    pending = publish(w, "Pending for both.")
    held = held_start()
    boot_here(start_concurrency: 1, on_start: fn id -> if id == first, do: held.(id) end)
    assert_receive {:held, ^first, starter}, 10_000
    expire(second)
    send(starter, :go)

    eventually(fn ->
      state = :sys.get_state(Deliveries)
      state.starting == %{} and :queue.is_empty(state.queue)
    end)

    # posted by the one that is alive, once
    assert {^pending, _, _, _} = next_post()
    assert_quiet()
    assert delivering(:here) == 1

    tick(:here)
    assert EventSubscriptions.fetch(second) == :error
  end

  # -- the key of a subscription (MC36) ----------------------------------------------

  # `w` with a member of its own whose key the test can revoke, and a second key of that member
  defp two_keys(w) do
    user = KeyHelpers.person(w.network, "ines")
    first = KeyHelpers.new_key(user, w.network)
    second = KeyHelpers.new_key(user, w.network)
    {%{w | pedro: first.token}, first, second}
  end

  defp assert_terminated do
    assert {"terminated", _, _, _} = next_post()
    assert_quiet()
  end

  test "MC36 the key that refreshes on the other server is the one that counts", w do
    {w, first, second} = two_keys(w)
    key = secret()
    boot(:here)
    boot(w.other)
    %{"id" => sub} = subscribe(w, w.one, key)
    delivered(w, sub, "Followed by the first key.")

    subscribe(%{w | pedro: second.token}, w.two, key)
    KeyHelpers.revoke(first)
    delivered(w, sub, "The first key is gone.")
    assert_quiet()

    KeyHelpers.revoke(second)
    assert_terminated()
    assert EventSubscriptions.fetch(sub) == :error
    # the round stops the delivery left on the server that lost the row
    tick(:here)
    tick(w.other)
    assert delivering(:here) + delivering(w.other) == 0
  end

  test "MC36 a refresh on another server that crosses the end of the old key keeps the subscription",
       w do
    {w, first, second} = two_keys(w)
    key = secret()
    boot(:here)
    boot(w.other)
    %{"id" => sub} = subscribe(w, w.one, key)
    delivered(w, sub, "Before the crossing.")
    gate = KeyHelpers.gate("DELETE", "xmin")

    KeyHelpers.revoke(first)
    KeyHelpers.wait_at_gate()
    refresh = Task.async(fn -> subscribe(%{w | pedro: second.token}, w.two, key) end)

    # the row holds the second key while the removal for the first one still waits
    KeyHelpers.wait(fn -> stored(sub).key_id == second.id end)
    KeyHelpers.release(gate)
    Task.await(refresh, 60_000)

    delivered(w, sub, "Followed by the second key.")
    assert_quiet()
  end

  test "MC36 without an answer of the accounts database nothing is posted and nothing ends", w do
    {w, first, _second} = two_keys(w)
    boot(w.other)
    %{"id" => sub} = subscribe(w, w.two, secret())
    delivered(w, sub, "Received before the failure.")
    cursor = stored(sub).cursor

    repo = [Tejente.Accounts.Supervisor, Tejente.Accounts.Shared.Infrastructure.Repo]
    :ok = there(w.other.peer, Supervisor, :terminate_child, repo)
    missed = publish(w, "Published during the failure.")
    # neither the event nor a `terminated`
    assert_quiet()
    assert stored(sub).cursor == cursor
    assert delivering(w.other) == 1

    {:ok, _} = there(w.other.peer, Supervisor, :restart_child, repo)
    assert {^missed, _, _, _} = next_post(30_000)

    KeyHelpers.revoke(first)
    assert_terminated()
  end

  test "MC27 a request refused for its arguments moves nothing", w do
    delivery = %{"mode" => "webhook", "url" => w.url, "secret" => secret()}
    headers = %{"mcp-name" => "knowledge.handoff"}

    call = fn port, arguments ->
      params = %{"name" => "knowledge.handoff", "arguments" => arguments, "delivery" => delivery}
      rpc(port, w.pedro, w.network, "events/subscribe", params, headers).message
    end

    assert %{"result" => %{"id" => sub}} = call.(w.one, %{})
    before = generation(sub)

    # `false` is not "no arguments": the library refuses it
    assert %{"error" => _} = call.(w.two, false)
    assert generation(sub) == before
  end
end
