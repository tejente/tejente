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
end
