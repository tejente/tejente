defmodule TejenteWeb.Mcp.OpenDeliveriesTest do
  # MC38, MC39 (ADR-126): a stream or webhook that is already open follows the access of its member and, for a
  # stream, its key as they are now. The configuration of the network lives 100 ms in tests
  # (`config/test.exs`), so no test waits less to pass: it waits past that lifetime, or makes it long.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.OAuth.{ListConnections, RevokeConnection}
  alias Tejente.Accounts.Shared.Infrastructure.Repo, as: Accounts
  alias Tejente.Knowledge.Shared.Infrastructure.Repo, as: Knowledge
  alias Tejente.Networks.Memberships.Application.{AddMember, RemoveMember, RevokeRole}
  alias Tejente.Networks.Memberships.Application.UpdateMember
  alias Tejente.Networks.Networks.Application.{DeleteNetwork, ResumeNetwork, SuspendNetwork}
  alias Tejente.Networks.Shared.Infrastructure.Repo, as: Networks
  alias Tejente.Shared.Actor
  alias TejenteWeb.Composition
  alias TejenteWeb.Mcp.ConfigCache
  alias TejenteWeb.Test.{AuthHelpers, KeyHelpers, OAuthFlow}

  @areas [%{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}]
  @subscribe "knowledge.claim.subscribe"
  # well past the lifetime of the cache of the tests
  @past_lifetime 400

  setup_all do
    real_connections()
    use_disk_vault()
    {:ok, _} = Application.ensure_all_started(:inets)
    :ok
  end

  setup do
    # a server per test: what serves a stream keeps a connection of each repo until it dies
    {:ok, server} =
      start_supervised(
        {Bandit,
         plug: TejenteWeb.Endpoint,
         port: 0,
         ip: :loopback,
         startup_log: false,
         thousand_island_options: [shutdown_timeout: 100]}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    Knowledge.query!("DELETE FROM knowledge.event_subscriptions", [])
    Accounts.query!("DELETE FROM accounts.oauth_pins", [])
    forget_verifications()

    on_exit(fn ->
      stop_webhook_deliveries()
      forget_verifications()
    end)

    network = create_network(unique("od"), @areas)
    seed_roles(network, ["role:manager"])
    admin = member_permissions(true) ++ ["networks.area.manage"]
    user = AuthHelpers.create_user()
    add_member(network, user, "pedro", ["role:employee"])
    root = AuthHelpers.create_user()
    add_member(network, root, "root", [], true)

    {:ok,
     port: port,
     network: network,
     marta: member(network, "marta", :person, ["role:partner"], admin, true),
     user: user,
     key: KeyHelpers.new_key(user, network),
     root: root}
  end

  # the library limits the verifications of one host, which every module shares
  defp forget_verifications,
    do: :ets.match_delete(Phantom.Event.Webhook.Verified, {{:host, :_, :_}, :_, :_})

  # --- what happens in the network ---------------------------------------------

  defp tool(w, name, args) do
    result = call(w.port, w.marta, w.network, name, args)
    assert %{error?: false, body: body} = result, inspect(result)
    body
  end

  defp publish(w, text) do
    tool(w, "propose", %{
      "requestId" => unique("req"),
      "type" => "new",
      "area" => "projects",
      "text" => text,
      "source" => %{"location" => "drive://a", "excerpt" => text}
    })["claimId"]
  end

  defp decide(w, id, action, extra \\ %{}) do
    args = Map.merge(%{"requestId" => unique("req"), "ids" => [id], "action" => action}, extra)
    assert %{"results" => [%{"ok" => true}]} = tool(w, "decide", args)
  end

  defp dispute(w, id),
    do:
      tool(w, "dispute", %{
        "requestId" => unique("req"),
        "id" => id,
        "type" => "doubtful",
        "reason" => "It changed."
      })

  defp restrict(w),
    do:
      tool(w, "manage_areas", %{
        "action" => "update",
        "areaId" => "projects",
        "policy" => %{"defaultVisibility" => "role:partner"}
      })

  defp deposit(w, text),
    do:
      tool(w, "custody", %{
        "action" => "deposit",
        "requestId" => unique("req"),
        "area" => "projects",
        "title" => text,
        "text" => text
      })["documentId"]

  defp work(w, extra \\ %{}),
    do:
      tool(
        w,
        "work",
        Map.merge(
          %{
            "action" => "create",
            "requestId" => unique("req"),
            "area" => "projects",
            "title" => "Check the roof"
          },
          extra
        )
      )

  defp handoff(w, to),
    do:
      tool(w, "handoff", %{
        "action" => "send",
        "requestId" => unique("req"),
        "to" => to,
        "area" => "projects",
        "text" => "Please review."
      })["handoffId"]

  defp approved_workflow(w) do
    created =
      tool(w, "workflow", %{
        "action" => "create",
        "requestId" => unique("req"),
        "area" => "projects",
        "name" => "Offer",
        "phases" => [
          %{
            "name" => "Draft",
            "responsible" => %{"person" => "marta"},
            "closes" => "A draft",
            "workTitle" => "Draft for {case}"
          }
        ]
      })

    decide(w, created["versionId"], "approve")
  end

  defp start_case(w),
    do:
      tool(w, "workflow", %{
        "action" => "case-start",
        "requestId" => unique("req"),
        "area" => "projects",
        "name" => "Acme"
      })["caseId"]

  # An event written without going through a request, which needs the database that a test has broken.
  defp deps(w) do
    {:ok, config, _status} = Composition.load_config(w.network)
    Composition.deps(w.network, config, caller: %{actor: "marta"})
  end

  defp append(deps, type, stream) do
    id = "event_" <> Ecto.UUID.generate()

    event = %{
      id: id,
      type: type,
      at: DateTime.utc_now(),
      actor: "marta",
      area: "projects",
      stream: stream,
      data: %{}
    }

    deps.uow.in_areas(deps.scope, ["projects"], fn tx -> :ok = deps.events.append(tx, [event]) end)

    id
  end

  # --- what arrives ------------------------------------------------------------

  defp stream(w, event, args, token \\ nil) do
    stream = open_stream(w.port, token || w.key.token, w.network, event, args)
    {{"notifications/events/active", _}, stream} = next_notification(stream, 5_000)
    stream
  end

  # heartbeats aside, the next notification of the stream: `{:event, data}`, `:terminated`, `:error`, `:none`
  defp next(stream, timeout \\ 5_000) do
    case next_notification(stream, timeout) do
      {{"notifications/events/heartbeat", _}, stream} ->
        next(stream, timeout)

      {{"notifications/events/event", params}, stream} ->
        {{:event, params["data"], params["eventId"]}, stream}

      {{"notifications/events/terminated", _}, stream} ->
        {:terminated, stream}

      {{"notifications/events/error", _}, stream} ->
        {:error, stream}

      # the answer of the request, once the stream has ended
      {{nil, _}, stream} ->
        next(stream, timeout)

      {:timeout, stream} ->
        {:none, stream}

      {{:closed, _}, stream} ->
        {:none, stream}
    end
  end

  defp assert_event(stream) do
    assert {{:event, data, id}, stream} = next(stream)
    {data, id, stream}
  end

  # nothing for several reads (200 ms) of any delivery
  defp assert_quiet(stream) do
    assert {:none, stream} = next(stream, 1_000)
    stream
  end

  # until the event arrives, past the errors of the reads that failed
  defp assert_recovers(stream, id) do
    case next(stream) do
      {:error, stream} -> assert_recovers(stream, id)
      {got, stream} -> assert_got(got, id, stream)
    end
  end

  defp assert_got(got, id, stream) do
    assert {:event, _, ^id} = got
    stream
  end

  defp webhook(w, event, args, token \\ nil) do
    delivery = %{
      "mode" => "webhook",
      "url" => start_receiver(self()),
      "secret" => "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))
    }

    params = %{"name" => event, "arguments" => args, "delivery" => delivery}

    %{message: message} =
      rpc(w.port, token || w.key.token, w.network, "events/subscribe", params, %{
        "mcp-name" => event
      })

    assert %{"result" => %{"id" => id}} = message
    id
  end

  # the next post that is not a verification
  defp next_post(timeout \\ 5_000) do
    receive do
      {:post, body, _headers} ->
        case JSON.decode!(body) do
          %{"type" => "verification"} -> next_post(timeout)
          %{"type" => "terminated"} -> :terminated
          decoded -> {:event, decoded["data"], decoded["eventId"]}
        end
    after
      timeout -> :none
    end
  end

  defp assert_post do
    assert {:event, data, id} = next_post()
    {data, id}
  end

  defp assert_no_post, do: assert(next_post(1_000) == :none)

  defp row?(sub),
    do:
      Knowledge.query!("SELECT 1 FROM knowledge.event_subscriptions WHERE id = $1", [sub]).rows !=
        []

  # --- lost access, one test per event -----------------------------------------

  # `before` makes what the events need; `happen` writes one event of the kind
  defp area_case("knowledge.change"),
    do:
      {fn w -> [publish(w, "Old one."), publish(w, "Old two.")] end,
       fn w, ids, n -> decide(w, Enum.at(ids, n), "archive", %{"reason" => "Done."}) end}

  defp area_case("knowledge.expiry"),
    do: {fn w -> publish(w, "To renew.") end, fn w, id, _n -> decide(w, id, "renew") end}

  defp area_case("knowledge.dispute"),
    do:
      {fn w -> [publish(w, "Doubt one."), publish(w, "Doubt two.")] end,
       fn w, ids, n -> dispute(w, Enum.at(ids, n)) end}

  defp area_case("knowledge.suspicion"),
    do:
      {fn w ->
         for n <- 1..2 do
           norm = publish(w, "Norm #{n}.")
           on = publish(w, "Built on norm #{n}.")

           tool(w, "link", %{
             "requestId" => unique("req"),
             "from" => on,
             "to" => norm,
             "type" => "depends_on"
           })

           norm
         end
       end, fn w, norms, n -> dispute(w, Enum.at(norms, n)) end}

  defp area_case("knowledge.custody"),
    do:
      {fn w -> [deposit(w, "Plan one."), deposit(w, "Plan two.")] end,
       fn w, ids, n ->
         tool(w, "custody", %{
           "action" => "retire",
           "requestId" => unique("req"),
           "documentId" => Enum.at(ids, n)
         })
       end}

  defp area_case("knowledge.work"), do: {fn _ -> nil end, fn w, _, _ -> work(w) end}

  defp area_case("knowledge.workflow"),
    do: {&approved_workflow/1, fn w, _, _ -> start_case(w) end}

  for event <- ~w(knowledge.change knowledge.expiry knowledge.dispute knowledge.suspicion
                  knowledge.custody knowledge.work knowledge.workflow) do
    test "MC38 #{event}: who loses the area gets nothing written after it, and both end", w do
      event = unquote(event)
      {before, happen} = area_case(event)
      made = before.(w)
      stream = stream(w, event, %{"area" => "projects"})
      sub = webhook(w, event, %{"area" => "projects"})

      happen.(w, made, 0)
      {_, _, stream} = assert_event(stream)
      assert_post()
      drain(stream)
      drain_posts()

      stream = drain(stream)
      restrict(w)
      Process.sleep(@past_lifetime)
      happen.(w, made, 1)

      {said, stream} = next(stream)
      # both at once, so a red run shows the two
      assert {said, next_post()} == {:terminated, :terminated}
      assert_quiet(stream)
      assert_no_post()
      refute row?(sub)
    end
  end

  # what one action writes may be several events of the kind
  defp drain(stream) do
    case next(stream, 600) do
      {{:event, _, _}, stream} -> drain(stream)
      {:none, stream} -> stream
    end
  end

  defp drain_posts do
    case next_post(600) do
      :none -> :ok
      _ -> drain_posts()
    end
  end

  # --- roles -------------------------------------------------------------------

  test "MC38 knowledge.handoff: who loses a role gets nothing sent to it, and still what is by name",
       w do
    # a role is sent to only while somebody holds it
    member(w.network, "ana", :person, ["role:manager"])

    {:ok, _} =
      UpdateMember.run(%{
        actor: w.root.actor,
        network: w.network,
        actor_id: "pedro",
        add_roles: ["role:manager"]
      })

    stream = stream(w, "knowledge.handoff", %{})
    webhook(w, "knowledge.handoff", %{})

    first = handoff(w, "role:manager")
    {%{"handoff" => ^first}, _, stream} = assert_event(stream)
    assert {%{"handoff" => ^first}, _} = assert_post()

    {:ok, _} =
      RevokeRole.run(%{
        actor: w.root.actor,
        network: w.network,
        actor_id: "pedro",
        roles: ["role:manager"],
        request_id: unique("r")
      })

    Process.sleep(@past_lifetime)
    handoff(w, "role:manager")
    by_name = handoff(w, "pedro")

    {data, _, stream} = assert_event(stream)
    assert {data["handoff"], elem(assert_post(), 0)["handoff"]} == {by_name, by_name}
    assert_quiet(stream)
    assert_no_post()
  end

  test "MC38 who gains access gets the new events on what was already open without arguments",
       w do
    restrict(w)
    stream = stream(w, "knowledge.work", %{})
    webhook(w, "knowledge.work", %{})
    work(w, %{"assignees" => ["pedro"]})
    stream = assert_quiet(stream)
    assert_no_post()

    {:ok, _} =
      UpdateMember.run(%{
        actor: w.root.actor,
        network: w.network,
        actor_id: "pedro",
        add_roles: ["role:partner"]
      })

    Process.sleep(@past_lifetime)
    %{"workId" => id} = work(w, %{"assignees" => ["pedro"]})

    {data, _, _} = assert_event(stream)
    assert {data["work"], elem(assert_post(), 0)["work"]} == {id, id}
  end

  # what was just opened may find an entry of before the grant that let it be opened
  test "MC38 an old entry never ends what was opened after an access was given", w do
    lifetime(60_000)
    restrict(w)
    {:ok, old, _} = ConfigCache.load_config(w.network)

    {:ok, _} =
      UpdateMember.run(%{
        actor: w.root.actor,
        network: w.network,
        actor_id: "pedro",
        add_roles: ["role:partner"]
      })

    assert {:ok, ^old, _} = ConfigCache.load_config(w.network)

    stream = stream(w, "knowledge.change", %{"area" => "projects"})
    sub = webhook(w, "knowledge.change", %{"area" => "projects"})
    id = publish(w, "After the grant.")

    {%{"claim" => ^id}, _, stream} = assert_event(stream)
    assert {%{"claim" => ^id}, _} = assert_post()
    assert_quiet(stream)
    assert row?(sub)
  end

  # --- a member who is gone, a network suspended or deleted ---------------------

  defp remove(w),
    do: :ok = RemoveMember.run(%{actor: w.root.actor, network: w.network, actor_id: "pedro"})

  # the name of who was removed is reserved for ever by the screens: only a restore gives it back
  defp bring_back(w) do
    Networks.query!(
      "DELETE FROM networks.reserved_actors WHERE network_id = $1 AND actor_id = 'pedro'",
      [w.network]
    )

    :ok =
      AddMember.run(%{
        actor: Actor.system(),
        network: w.network,
        user_id: w.user.id,
        actor_id: "pedro",
        kind: :person,
        roles: ["role:employee"],
        admin: false
      })
  end

  for event <- ~w(knowledge.work knowledge.custody knowledge.handoff) do
    test "MC38 a removed member: the stream of #{event} without arguments ends", w do
      stream = stream(w, unquote(event), %{})
      remove(w)

      assert {:terminated, stream} = next(stream)
      assert_quiet(stream)
    end
  end

  test "MC38 a removed member: the webhook posts nothing, keeps its row and goes on when back",
       w do
    sub = webhook(w, "knowledge.work", %{})
    %{"workId" => first} = work(w, %{"assignees" => ["pedro"]})
    assert {%{"work" => ^first}, _} = assert_post()
    drain_posts()

    remove(w)
    Process.sleep(@past_lifetime)
    missed = append(deps(w), "WorkStateChanged", "work:" <> first)
    assert_no_post()
    assert row?(sub)

    bring_back(w)
    assert {_, ^missed} = assert_post()
    assert row?(sub)
  end

  test "MC38 a suspended network: the webhook posts nothing and keeps its row, the stream stays",
       w do
    id = publish(w, "Before the suspension.")
    stream = stream(w, "knowledge.change", %{"area" => "projects"})
    sub = webhook(w, "knowledge.change", %{"area" => "projects"})

    {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: w.network})
    Process.sleep(@past_lifetime)
    missed = append(deps(w), "ClaimPublished", "claim:" <> id)

    # as a new poll, the stream goes on reading a suspended network
    {_, ^missed, stream} = assert_event(stream)
    assert_quiet(stream)
    assert_no_post()
    assert row?(sub)

    {:ok, _} = ResumeNetwork.run(%{actor: Actor.system(), id: w.network})
    assert {_, ^missed} = assert_post()
  end

  test "MC38 a deleted network ends its stream", w do
    stream = stream(w, "knowledge.work", %{})
    {:ok, _} = DeleteNetwork.run(%{actor: Actor.system(), id: w.network})

    assert {:terminated, stream} = next(stream)
    assert_quiet(stream)
  end

  # --- the key of a stream -----------------------------------------------------

  defp follow(w, token \\ nil), do: stream(w, "knowledge.change", %{"area" => "projects"}, token)

  defp delivered(w, stream, text) do
    claim = publish(w, text)
    {%{"claim" => ^claim}, _, stream} = assert_event(stream)
    stream
  end

  defp assert_ended(w, stream) do
    publish(w, "Written after the end.")
    assert {:terminated, stream} = next(stream)
    assert_quiet(stream)
  end

  for {what, cut} <- [
        {"revoked", quote(do: &KeyHelpers.revoke/1)},
        {"expired", quote(do: &KeyHelpers.expire/1)},
        {"left without the permission", quote(do: &KeyHelpers.take_away(&1, unquote(@subscribe)))}
      ] do
    test "MC39 a stream whose API key is #{what} gets one terminated and nothing after", w do
      stream = delivered(w, follow(w), "Before.")
      unquote(cut).(w.key)
      assert_ended(w, stream)
    end
  end

  test "MC39 revoking another key of the same person changes nothing", w do
    other = KeyHelpers.new_key(w.user, w.network)
    stream = delivered(w, follow(w), "Before.")
    KeyHelpers.revoke(other)

    stream = delivered(w, stream, "Still followed.")
    assert_quiet(stream)
  end

  describe "OAuth connections" do
    setup w do
      OAuthFlow.pilot([w.network])

      %{"access_token" => token, "client_id" => client} =
        OAuthFlow.connect(w.user.email, w.network, "write")

      {:ok, token: token, client: client}
    end

    defp revoke_connection(w) do
      {:ok, [connection]} = ListConnections.run(%{user_id: w.user.id, network: w.network})
      {:ok, _} = RevokeConnection.run(%{user_id: w.user.id, connection_id: connection.id})
    end

    defp expire_refresh(w),
      do:
        Accounts.query!(
          "UPDATE oauth_tokens SET inserted_at = inserted_at - interval '31 days' WHERE sub = $1",
          [w.user.id]
        )

    defp expire_access(w),
      do: Accounts.query!("UPDATE oauth_tokens SET expires_at = 0 WHERE sub = $1", [w.user.id])

    test "MC39 a revoked connection ends its stream", w do
      stream = delivered(w, follow(w, w.token), "Before.")
      revoke_connection(w)
      assert_ended(w, stream)
    end

    test "MC39 an agent that hands its token back at /oauth/revoke ends its stream", w do
      stream = delivered(w, follow(w, w.token), "Before.")
      assert OAuthFlow.revoke(w.token, w.client).status == 200
      assert_ended(w, stream)
    end

    test "MC39 a stream outlives its access token while a token lives, and ends with the last",
         w do
      stream = delivered(w, follow(w, w.token), "Before.")
      expire_access(w)
      stream = delivered(w, stream, "The refresh token lives.")

      expire_refresh(w)
      assert_ended(w, stream)
    end

    test "MC39 with OAuth off a stream is given nothing and is not ended, and goes on after", w do
      stream = delivered(w, follow(w, w.token), "Before.")
      Application.put_env(:tejente_web, TejenteWeb.OAuth, enabled_networks: [])
      missed = publish(w, "Published while it is off.")
      stream = assert_quiet(stream)

      OAuthFlow.pilot([w.network])
      assert {{:event, %{"claim" => ^missed}, _}, _} = next(stream)
    end
  end

  # --- a database that does not answer -----------------------------------------

  # the table is gone for a while, so what reads it raises
  defp without(repo, table, fun) do
    [schema, name] = String.split(table, ".")
    repo.query!("ALTER TABLE #{table} RENAME TO #{name}_gone")

    try do
      fun.()
    after
      repo.query!("ALTER TABLE #{schema}.#{name}_gone RENAME TO #{name}")
    end
  end

  # several reads fail, and none says anything but that
  defp assert_waits(stream) do
    for _ <- 1..3, reduce: stream do
      stream ->
        assert {:error, stream} = next(stream)
        stream
    end
  end

  for {what, repo, table} <- [
        {"the check of the key", Accounts, "accounts.api_keys"},
        {"the load of the configuration", Networks, "networks.memberships"}
      ] do
    test "MC39 a database that fails on #{what}: the stream waits and misses nothing", w do
      id = publish(w, "Before the failure.")
      stream = follow(w)
      deps = deps(w)

      {missed, stream} =
        without(unquote(repo), unquote(table), fn ->
          Process.sleep(@past_lifetime)
          missed = append(deps, "ClaimPublished", "claim:" <> id)
          {missed, assert_waits(stream)}
        end)

      stream = assert_recovers(stream, missed)
      assert_quiet(stream)
    end
  end

  test "MC39 knowledge.workflow waits too when its configuration cannot be loaded", w do
    approved_workflow(w)
    case_id = start_case(w)
    stream = stream(w, "knowledge.workflow", %{"case" => case_id})
    deps = deps(w)

    {missed, stream} =
      without(Networks, "networks.memberships", fn ->
        Process.sleep(@past_lifetime)
        missed = append(deps, "CaseAdvanced", "case:" <> case_id)
        {missed, assert_waits(stream)}
      end)

    stream = assert_recovers(stream, missed)
    assert_quiet(stream)
  end

  # --- the cache ---------------------------------------------------------------

  defp lifetime(ms) do
    before = Application.fetch_env(:tejente_web, :events_config_ms)
    Application.put_env(:tejente_web, :events_config_ms, ms)

    on_exit(fn ->
      case before do
        {:ok, ms} -> Application.put_env(:tejente_web, :events_config_ms, ms)
        :error -> Application.delete_env(:tejente_web, :events_config_ms)
      end
    end)
  end

  # queries on the schema of the networks, which only a load of the configuration makes here
  defp count_loads do
    test = self()
    event = Networks.config()[:telemetry_prefix] ++ [:query]
    id = unique("loads")

    :telemetry.attach(
      id,
      event,
      fn _, _, %{source: source}, _ -> send(test, {:loaded, source}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  defp loads(found \\ []) do
    receive do
      {:loaded, source} -> loads([source | found])
    after
      0 -> found
    end
  end

  test "MC38 the streams and webhooks of a network share one load of its configuration", w do
    lifetime(60_000)
    streams = for _ <- 1..3, do: follow(w)
    for _ <- 1..2, do: webhook(w, "knowledge.change", %{"area" => "projects"})
    Process.sleep(@past_lifetime)
    {:ok, _, _} = ConfigCache.load_config(w.network)

    count_loads()
    # several reads (200 ms) of each of the five
    Process.sleep(1_000)
    assert loads() == []

    # and they were reading all along
    id = publish(w, "Read by all five.")

    for stream <- streams do
      {%{"claim" => ^id}, _, _} = assert_event(stream)
    end

    for _ <- 1..2, do: assert({%{"claim" => ^id}, _} = assert_post())
  end

  test "MC38 a poll and the opening of a stream or webhook do not use the cache", w do
    lifetime(60_000)
    id = publish(w, "An old claim.")
    stream = follow(w)
    Process.sleep(@past_lifetime)
    {:ok, old, _} = ConfigCache.load_config(w.network)
    restrict(w)

    for {event, args} <- [
          {"knowledge.change", %{"area" => "projects"}},
          {"knowledge.change", %{"claim" => id}},
          {"knowledge.workflow", %{"area" => "projects"}}
        ] do
      params = %{"name" => event, "arguments" => args, "cursor" => "0"}
      delivery = %{"mode" => "webhook", "url" => start_receiver(self())}
      secret = "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))
      delivery = Map.put(delivery, "secret", secret)

      for {method, params} <- [
            {"events/poll", params},
            {"events/stream", params},
            {"events/subscribe", Map.put(params, "delivery", delivery)}
          ] do
        %{message: message} =
          rpc(w.port, w.key.token, w.network, method, params, %{"mcp-name" => event})

        assert %{"error" => _} = message, "#{method} #{event} #{inspect(args)}"
      end
    end

    # the old entry was alive all along, and the stream that was open is the one that uses it
    assert {:ok, ^old, _} = ConfigCache.load_config(w.network)
    missed = append(deps(w), "ClaimPublished", "claim:" <> id)
    {_, ^missed, _} = assert_event(stream)
  end
end
