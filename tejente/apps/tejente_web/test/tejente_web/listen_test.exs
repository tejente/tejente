defmodule TejenteWeb.ListenTest do
  # `GET /n/:network/listen` (MC17, MC18, MC20, MC21): a temporary token that only answers whether a
  # handoff arrived, over HTTP.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.RevokeApiKey
  alias Tejente.Accounts.OAuth.RecordConnection
  alias Tejente.Networks.Memberships.Application.RemoveMember
  alias TejenteWeb.{ListenToken, PubSubRelay, SignedLinks}
  alias TejenteWeb.Test.AuthHelpers

  @all ~w(knowledge.handoff.read knowledge.handoff.write knowledge.claim.read)
  @wait 1_500

  setup_all do
    real_connections()
    previous = Application.get_env(:tejente_web, :listen)
    # the recheck is longer than the wait: what answers at once is the network notice
    Application.put_env(:tejente_web, :listen, wait_ms: @wait, recheck_ms: 10_000)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, :listen, previous),
        else: Application.delete_env(:tejente_web, :listen)
    end)

    # the client of the listener: a connection per request, or a long poll would queue the others
    {:ok, _} = Application.ensure_all_started(:inets)
    {:ok, _} = :inets.start(:httpc, profile: :listener)

    :ok =
      :httpc.set_options(
        [max_keep_alive_length: 0, max_pipeline_length: 0, max_sessions: 20],
        :listener
      )

    on_exit(fn -> :inets.stop(:httpc, :listener) end)

    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("l"), areas())
    ana = agent(port, network, "ana", ["role:manager"])
    bob = agent(port, network, "bob", [])
    {:ok, network: network, ana: ana, bob: bob}
  end

  defp agent(port, network, actor_id, roles) do
    user = AuthHelpers.create_user(["admin"])
    add_member(network, user, actor_id, roles)
    conn = AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), user, @all, network)
    token = token(conn)
    %{body: %{"id" => key_id}} = call(port, token, network, "whoami", %{})
    %{user: user, key: token, key_id: key_id}
  end

  defp listen_token(ctx, agent, overrides \\ %{}) do
    %{
      network: ctx.network,
      user_id: agent.user.id,
      key_id: agent.key_id,
      since: DateTime.utc_now(),
      expires_at: DateTime.add(DateTime.utc_now(), 3600)
    }
    |> Map.merge(overrides)
    |> ListenToken.sign()
  end

  defp request(ctx, method, path, bearer, body \\ nil) do
    url = ~c"http://127.0.0.1:#{ctx.port}#{path}"

    headers =
      if bearer, do: [{~c"authorization", String.to_charlist("Bearer " <> bearer)}], else: []

    args =
      if body, do: {url, headers, ~c"application/octet-stream", body}, else: {url, headers}

    {:ok, {{_, status, _}, _, resp}} =
      :httpc.request(method, args, [autoredirect: false], [body_format: :binary], :listener)

    {status, resp}
  end

  defp listen(ctx, bearer, network \\ nil),
    do: request(ctx, :get, "/n/#{network || ctx.network}/listen", bearer)

  defp received(ctx, bearer) do
    assert {200, body} = listen(ctx, bearer)
    JSON.decode!(body)
  end

  defp send_handoff(ctx, from, to, extra \\ %{}) do
    args = %{
      "action" => "send",
      "requestId" => unique("request"),
      "to" => to,
      "area" => "projects",
      "text" => "Please review."
    }

    %{error?: false, body: %{"handoffId" => id}} =
      call(ctx.port, from.key, ctx.network, "handoff", Map.merge(args, extra))

    id
  end

  test "MC17 nothing answers false when the wait ends", ctx do
    token = listen_token(ctx, ctx.ana)
    {micros, body} = :timer.tc(fn -> received(ctx, token) end)

    assert body == %{"received" => false}
    assert micros >= @wait * 1000
  end

  test "MC17 a handoff that arrives while waiting answers at once", ctx do
    token = listen_token(ctx, ctx.ana)

    waiting = Task.async(fn -> :timer.tc(fn -> received(ctx, token) end) end)
    Process.sleep(300)
    send_handoff(ctx, ctx.bob, "ana")
    PubSubRelay.network_changed(ctx.network)

    assert {micros, %{"received" => true}} = Task.await(waiting)
    assert micros < @wait * 1000
  end

  test "MC17 one sent before the request, after the listen started, is not lost", ctx do
    token = listen_token(ctx, ctx.ana)
    send_handoff(ctx, ctx.bob, "ana")

    assert received(ctx, token) == %{"received" => true}
  end

  test "MC17 what was already waiting, what the key sent and acknowledgements do not count",
       ctx do
    id = send_handoff(ctx, ctx.bob, "ana")
    after_it = listen_token(ctx, ctx.ana)
    sender = listen_token(ctx, ctx.bob)

    send_handoff(ctx, ctx.bob, "ana")
    Process.sleep(10)
    after_both = listen_token(ctx, ctx.ana)

    %{error?: false} =
      call(ctx.port, ctx.ana.key, ctx.network, "handoff", %{
        "action" => "ack",
        "requestId" => unique("request"),
        "handoffId" => id
      })

    assert received(ctx, sender) == %{"received" => false}
    assert received(ctx, after_both) == %{"received" => false}
    assert received(ctx, after_it) == %{"received" => true}
  end

  test "MC17 a reply to what I sent counts", ctx do
    id = send_handoff(ctx, ctx.ana, "bob")
    token = listen_token(ctx, ctx.ana)

    %{error?: false} =
      call(ctx.port, ctx.bob.key, ctx.network, "handoff", %{
        "action" => "reply",
        "requestId" => unique("request"),
        "handoffId" => id,
        "text" => "Done."
      })

    assert received(ctx, token) == %{"received" => true}
  end

  test "MC18 an expired token is gone", ctx do
    token = listen_token(ctx, ctx.ana, %{expires_at: DateTime.add(DateTime.utc_now(), -1)})
    assert {410, _} = listen(ctx, token)
  end

  test "MC18 another network, a revoked key and a removed member are refused", ctx do
    token = listen_token(ctx, ctx.ana)
    other = create_network(unique("l"), areas())
    add_member(other, ctx.ana.user, "ana")
    assert {401, _} = listen(ctx, token, other)
    assert {401, _} = listen(ctx, listen_token(ctx, ctx.ana, %{key_id: ctx.bob.key_id}))

    :ok = RevokeApiKey.run(%{id: ctx.ana.key_id, actor: ctx.ana.user.actor})
    assert {401, _} = listen(ctx, token)

    bob = listen_token(ctx, ctx.bob)
    admin = AuthHelpers.create_user(["admin"])
    add_member(ctx.network, admin, "root", [], true)
    :ok = RemoveMember.run(%{actor: admin.actor, network: ctx.network, actor_id: "bob"})
    assert {401, _} = listen(ctx, bob)
  end

  test "MC18 an OAuth agent listens while its connection lives", ctx do
    {:ok, %{id: id}} =
      RecordConnection.run(%{
        user_id: ctx.ana.user.id,
        network: ctx.network,
        client_id: "client-1",
        client_name: "Muse",
        scopes: ["read", "propose", "work"]
      })

    token = listen_token(ctx, ctx.ana, %{key_id: id})
    send_handoff(ctx, ctx.bob, "ana")
    assert received(ctx, token) == %{"received" => true}

    Tejente.Accounts.OAuth.EctoRepository.revoke_connections(
      ctx.ana.user.id,
      ctx.network,
      "client-1",
      DateTime.utc_now()
    )

    assert {401, _} = listen(ctx, token)
  end

  test "MC20 a key holds three waiting requests and no more", ctx do
    token = listen_token(ctx, ctx.ana)
    waiting = for _ <- 1..3, do: Task.async(fn -> listen(ctx, token) end)
    Process.sleep(500)

    assert {429, _} = listen(ctx, token)
    assert Enum.all?(Task.await_many(waiting), &match?({200, _}, &1))
    assert {200, _} = listen(ctx, token)
  end

  test "MC21 the token opens no other door", ctx do
    token = listen_token(ctx, ctx.ana)
    net = ctx.network

    assert %{status: 401} = rpc(ctx.port, token, net, "tools/list")
    assert {401, _} = request(ctx, :get, "/api/me", token)
    assert {403, _} = request(ctx, :get, "/n/#{net}/downloads/#{token}", nil)
    assert {403, _} = request(ctx, :put, "/n/#{net}/uploads/#{token}", nil, "x")
    assert {302, _} = request(ctx, :get, "/n/#{net}/work", token)
    assert {:error, _} = SignedLinks.verify(:download, token)
  end

  test "MC21 the listen address takes no other credential", ctx do
    assert {401, _} = listen(ctx, ctx.ana.key)
    assert {401, _} = listen(ctx, nil)
    assert {401, _} = listen(ctx, "nonsense")

    upload =
      SignedLinks.url(:upload, ctx.network, %{user_id: ctx.ana.user.id}) |> Path.basename()

    assert {401, _} = listen(ctx, upload)
  end
end
