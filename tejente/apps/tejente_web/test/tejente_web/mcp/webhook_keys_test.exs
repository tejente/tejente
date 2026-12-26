defmodule TejenteWeb.Mcp.WebhookKeysTest do
  # MC36 (ADR-124): the webhooks of an agent end with its key or OAuth connection. One server; two are in
  # `webhooks_two_servers_test.exs`.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.OAuth.{ListConnections, RevokeConnection}
  alias Tejente.Accounts.Shared.Infrastructure.Repo, as: Accounts
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias TejenteWeb.Mcp.{Deliveries, Events, WebhookStore}
  alias TejenteWeb.Test.{KeyHelpers, OAuthFlow}

  @areas [%{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}]
  @subscribe "knowledge.claim.subscribe"

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    Repo.query!("DELETE FROM knowledge.event_subscriptions", [])
    :ets.match_delete(Phantom.Event.Webhook.Verified, {{:host, :_, :_}, :_, :_})
    on_exit(&stop_webhook_deliveries/0)

    network = create_network(unique("k"), @areas)
    user = KeyHelpers.person(network, "pedro")

    {:ok,
     port: port,
     network: network,
     marta: member(network, "marta", :person, ["role:partner"]),
     user: user,
     key: KeyHelpers.new_key(user, network),
     url: start_receiver(self()),
     secret: secret()}
  end

  defp secret, do: "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))

  defp subscribe_call(w, token, secret, headers \\ %{}) do
    params = %{
      "name" => "knowledge.change",
      "arguments" => %{"area" => "projects"},
      "delivery" => %{"mode" => "webhook", "url" => w.url, "secret" => secret}
    }

    headers = Map.put(headers, "mcp-name", "knowledge.change")
    rpc(w.port, token, w.network, "events/subscribe", params, headers).message
  end

  defp subscribe(w, token) do
    assert %{"result" => %{"id" => id}} = subscribe_call(w, token, w.secret)
    id
  end

  defp publish(w, text) do
    args = %{
      "requestId" => unique("req"),
      "type" => "new",
      "area" => "projects",
      "text" => text,
      "source" => %{"location" => "drive://a", "excerpt" => text}
    }

    call(w.port, w.marta, w.network, "propose", args).body["claimId"]
  end

  # the next post that is not a verification: `{claim or type, body, headers}`
  defp next_post(timeout \\ 10_000) do
    receive do
      {:post, body, headers} ->
        case JSON.decode!(body) do
          %{"type" => "verification"} -> next_post(timeout)
          decoded -> {decoded["data"]["claim"] || decoded["type"], body, headers}
        end
    after
      timeout -> :none
    end
  end

  # several polls (200 ms) of any delivery
  defp assert_quiet, do: assert(next_post(1_500) == :none)

  defp delivered(w, text) do
    id = publish(w, text)
    assert {^id, _, _} = next_post()
    id
  end

  # one `terminated`, signed, nothing else, and no row
  defp assert_ended(w, sub) do
    assert {"terminated", body, headers} = next_post()

    assert signed?(
             w.secret,
             headers["webhook-id"],
             headers["webhook-timestamp"],
             body,
             headers["webhook-signature"]
           )

    assert headers["x-mcp-subscription-id"] == sub
    assert row(sub) == nil
    publish(w, "Published after the end.")
    assert_quiet()
  end

  defp row(sub) do
    case Repo.query!(
           "SELECT key_id, user_id FROM knowledge.event_subscriptions WHERE id = $1",
           [sub]
         ).rows do
      [[key, user]] -> %{key_id: key, user_id: user}
      [] -> nil
    end
  end

  test "MC36 the row keeps the ids of the key and of its user", w do
    sub = subscribe(w, w.key.token)
    assert row(sub) == %{key_id: w.key.id, user_id: w.user.id}
  end

  test "MC36 a revoked key: nothing more is posted, one signed terminated and no row", w do
    sub = subscribe(w, w.key.token)
    delivered(w, "Before the revocation.")

    KeyHelpers.revoke(w.key)

    assert_ended(w, sub)
  end

  test "MC36 an event written right after the revocation is not posted", w do
    sub = subscribe(w, w.key.token)
    KeyHelpers.revoke(w.key)
    publish(w, "Written after the revocation.")

    assert {"terminated", _, _} = next_post()
    assert_quiet()
    assert row(sub) == nil
  end

  test "MC36 an expired key ends its webhook", w do
    sub = subscribe(w, w.key.token)
    delivered(w, "Before the expiry.")

    KeyHelpers.expire(w.key)

    assert_ended(w, sub)
  end

  test "MC36 a key left without the permission of the event ends its webhook", w do
    sub = subscribe(w, w.key.token)
    delivered(w, "Before the permission goes.")

    KeyHelpers.take_away(w.key, @subscribe)

    assert_ended(w, sub)
  end

  test "MC36 a key of the same person that did not subscribe is revoked: the webhook goes on",
       w do
    other = KeyHelpers.new_key(w.user, w.network)
    subscribe(w, w.key.token)

    KeyHelpers.revoke(other)

    delivered(w, "Still followed.")
    assert_quiet()
  end

  test "MC36 the last key that refreshed is the one that counts", w do
    second = KeyHelpers.new_key(w.user, w.network)
    sub = subscribe(w, w.key.token)
    delivered(w, "Followed by the first key.")

    assert subscribe(w, second.token) == sub
    assert row(sub).key_id == second.id

    KeyHelpers.revoke(w.key)
    delivered(w, "The first key is gone.")
    assert_quiet()

    KeyHelpers.revoke(second)
    assert_ended(w, sub)
  end

  test "MC36 a refresh that is refused leaves the key the subscription had", w do
    second = KeyHelpers.new_key(w.user, w.network)
    sub = subscribe(w, w.key.token)

    assert %{"error" => _} = subscribe_call(w, second.token, "not a secret")

    assert row(sub).key_id == w.key.id
  end

  # The delivery has judged the first key and is about to remove the row when the second one refreshes it.
  test "MC36 a refresh that crosses the end of the old key keeps the subscription", w do
    second = KeyHelpers.new_key(w.user, w.network)
    sub = subscribe(w, w.key.token)
    delivered(w, "Before the crossing.")
    gate = KeyHelpers.gate("DELETE", "xmin")

    KeyHelpers.revoke(w.key)
    KeyHelpers.wait_at_gate()
    refresh = Task.async(fn -> subscribe(w, second.token) end)

    # the row holds the second key while the removal for the first one still waits
    KeyHelpers.wait(fn -> row(sub).key_id == second.id end)
    KeyHelpers.release(gate)
    assert Task.await(refresh, 30_000) == sub

    delivered(w, "Followed by the second key.")
    assert_quiet()
    assert row(sub).key_id == second.id
  end

  # Both with the second key: the one refused puts the first key back after the other one was answered.
  test "MC36 a refused refresh puts nothing back over a refresh made since", w do
    second = KeyHelpers.new_key(w.user, w.network)
    sub = subscribe(w, w.key.token)
    gate = KeyHelpers.gate("UPDATE", "event_subscriptions SET key_id")
    # a connection of its own, or the client would send the next request behind this one
    refused =
      Task.async(fn ->
        subscribe_call(w, second.token, "not a secret", %{"connection" => "close"})
      end)

    KeyHelpers.wait_at_gate()

    assert subscribe(w, second.token) == sub
    KeyHelpers.release(gate)
    assert %{"error" => _} = Task.await(refused, 30_000)

    assert row(sub).key_id == second.id
    KeyHelpers.revoke(w.key)
    delivered(w, "Still followed by the second key.")
    assert_quiet()
  end

  # What the library does after the refusal, when the subscription was made again in between.
  test "MC36 what is deleted after the end of an old key leaves the new subscription", w do
    second = KeyHelpers.new_key(w.user, w.network)
    sub = subscribe(w, w.key.token)

    [%{assigns: assigns}] =
      Enum.filter(WebhookStore.list(TejenteWeb.Mcp.Router), &(&1.id == sub))

    stop_webhook_deliveries()

    %{rows: [[owner, generation]]} =
      Repo.query!(
        "SELECT owner, generation FROM knowledge.event_subscriptions WHERE id = $1",
        [sub]
      )

    lease = %{id: sub, network: w.network, owner: owner, generation: generation}

    session =
      Phantom.Session.new(nil,
        router: TejenteWeb.Mcp.Router,
        assigns: Map.put(assigns, :lease, lease)
      )

    KeyHelpers.revoke(w.key)
    assert {:error, _} = Events.authorize("knowledge.change", %{"area" => "projects"}, session)
    assert row(sub) == nil

    assert subscribe(w, second.token) == sub
    # this process is the delivery that ended: it holds the lease the new row happens to have
    Deliveries.started(lease)
    :ok = WebhookStore.delete(TejenteWeb.Mcp.Router, sub)

    assert row(sub).key_id == second.id
  end

  test "MC36 a row without a key is delivered as before and gets one at the next refresh", w do
    sub = subscribe(w, w.key.token)
    Repo.query!("UPDATE knowledge.event_subscriptions SET key_id = NULL, user_id = NULL")

    KeyHelpers.revoke(w.key)
    delivered(w, "No key is known for this row.")

    second = KeyHelpers.new_key(w.user, w.network)
    assert subscribe(w, second.token) == sub
    assert row(sub) == %{key_id: second.id, user_id: w.user.id}

    KeyHelpers.revoke(second)
    assert_ended(w, sub)
  end

  describe "OAuth connections" do
    setup w do
      OAuthFlow.pilot([w.network])
      %{"access_token" => token, "client_id" => client, "refresh_token" => refresh} = connect(w)
      {:ok, token: token, client: client, refresh: refresh}
    end

    defp connect(w, opts \\ []),
      do: OAuthFlow.connect(w.user.email, w.network, "write", opts)

    defp connections(w) do
      {:ok, connections} = ListConnections.run(%{user_id: w.user.id, network: w.network})
      connections
    end

    test "MC36 a revoked connection ends its webhook", w do
      sub = subscribe(w, w.token)
      delivered(w, "Before the revocation.")
      [connection] = connections(w)
      assert row(sub) == %{key_id: connection.id, user_id: w.user.id}

      {:ok, _} = RevokeConnection.run(%{user_id: w.user.id, connection_id: connection.id})

      assert_ended(w, sub)
    end

    # a new consent of the same client adds a connection; the one before is not revoked
    test "MC36 an agent that was connected again keeps its webhook until revoked", w do
      sub = subscribe(w, w.token)
      connect(w, client: w.client)
      assert [latest, _first] = connections(w)

      delivered(w, "Connected again.")
      assert_quiet()

      {:ok, _} = RevokeConnection.run(%{user_id: w.user.id, connection_id: latest.id})
      assert_ended(w, sub)
    end

    test "MC36 a connection whose tokens have all expired ends its webhook", w do
      sub = subscribe(w, w.token)
      delivered(w, "Before the expiry.")

      expire_refresh(w)
      expire_access(w)

      assert_ended(w, sub)
    end

    test "MC36 an access token still alive keeps the webhook after its refresh token expired",
         w do
      sub = subscribe(w, w.token)
      expire_refresh(w)

      delivered(w, "The access token lives.")
      assert_quiet()

      expire_access(w)
      assert_ended(w, sub)
    end

    test "MC36 an agent that hands its token back at /oauth/revoke ends its webhook", w do
      # registration does not give the `revoke` grant that the endpoint asks for
      let_revoke(w.client)
      sub = subscribe(w, w.token)
      delivered(w, "Before handing it back.")

      assert OAuthFlow.revoke(w.refresh, w.client).status == 200

      assert_ended(w, sub)
    end

    # The library writes the new token before it revokes the old refresh token, so one is live at all times:
    # the database refuses the revocation otherwise.
    test "MC36 a rotated refresh token keeps the webhook", w do
      subscribe(w, w.token)
      require_a_live_token_at_rotation()

      assert OAuthFlow.refresh(w.refresh, w.client).status == 200
      # only the new one is left
      Accounts.query!(
        "UPDATE oauth_tokens SET expires_at = 0 WHERE refresh_token_revoked_at IS NOT NULL"
      )

      delivered(w, "Followed with the new token.")
      assert_quiet()
    end

    test "MC36 with OAuth off the webhook is sent nothing, and goes on when it is on again", w do
      sub = subscribe(w, w.token)
      subscribed_at = cursor(sub)
      delivered(w, "Before it is off.")
      # saved once the receiver has answered
      KeyHelpers.wait(fn -> cursor(sub) != subscribed_at end)
      cursor = cursor(sub)

      Application.put_env(:tejente_web, TejenteWeb.OAuth, enabled_networks: [])
      missed = publish(w, "Published while it is off.")
      assert_quiet()
      assert row(sub)
      assert cursor(sub) == cursor

      OAuthFlow.pilot([w.network])
      assert {^missed, _, _} = next_post()
    end

    test "MC36 a connection revoked while OAuth is off ends its webhook", w do
      sub = subscribe(w, w.token)
      Application.put_env(:tejente_web, TejenteWeb.OAuth, enabled_networks: [])
      [connection] = connections(w)

      {:ok, _} = RevokeConnection.run(%{user_id: w.user.id, connection_id: connection.id})

      assert_ended(w, sub)
    end

    defp let_revoke(client_id) do
      client = Boruta.Ecto.Admin.get_client!(client_id)

      {:ok, _} =
        Boruta.Ecto.Admin.update_client(client, %{
          supported_grant_types: ["revoke" | client.supported_grant_types]
        })
    end

    defp expire_refresh(w),
      do:
        Accounts.query!(
          "UPDATE oauth_tokens SET inserted_at = inserted_at - interval '31 days' WHERE sub = $1",
          [w.user.id]
        )

    defp expire_access(w),
      do: Accounts.query!("UPDATE oauth_tokens SET expires_at = 0 WHERE sub = $1", [w.user.id])

    defp cursor(sub),
      do:
        Repo.query!("SELECT cursor FROM knowledge.event_subscriptions WHERE id = $1", [sub]).rows

    defp require_a_live_token_at_rotation do
      on_exit(fn ->
        Accounts.query!("DROP TRIGGER IF EXISTS test_rotation ON oauth_tokens")
        Accounts.query!("DROP FUNCTION IF EXISTS test_rotation()")
      end)

      Accounts.query!("""
      CREATE FUNCTION test_rotation() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF NOT EXISTS (SELECT 1 FROM oauth_tokens t WHERE t.client_id = NEW.client_id AND t.sub = NEW.sub
                       AND t.id <> NEW.id AND t.revoked_at IS NULL AND t.refresh_token_revoked_at IS NULL)
        THEN RAISE EXCEPTION 'no live token during the rotation'; END IF;
        RETURN NEW;
      END $$
      """)

      Accounts.query!("""
      CREATE TRIGGER test_rotation BEFORE UPDATE OF refresh_token_revoked_at ON oauth_tokens
      FOR EACH ROW EXECUTE FUNCTION test_rotation()
      """)
    end
  end
end
