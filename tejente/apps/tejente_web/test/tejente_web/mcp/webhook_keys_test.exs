defmodule TejenteWeb.Mcp.WebhookKeysTest do
  # MC36 (ADR-124): the webhooks of an agent end with its key or OAuth connection. One server; two are in
  # `webhooks_two_servers_test.exs`.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.OAuth.{ListConnections, RevokeConnection}
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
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

  defp subscribe_call(w, token, secret) do
    params = %{
      "name" => "knowledge.change",
      "arguments" => %{"area" => "projects"},
      "delivery" => %{"mode" => "webhook", "url" => w.url, "secret" => secret}
    }

    rpc(w.port, token, w.network, "events/subscribe", params, %{
      "mcp-name" => "knowledge.change"
    }).message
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
    hold_first_delete()

    KeyHelpers.revoke(w.key)
    wait_until_held()
    assert subscribe(w, second.token) == sub

    delivered(w, "Followed by the second key.")
    assert_quiet()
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
      %{"access_token" => token, "client_id" => client} = connect(w)
      {:ok, token: token, client: client}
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
  end

  # holds for three seconds the first delete of a judged row (it is told by its row version)
  defp hold_first_delete do
    on_exit(fn ->
      Repo.query!("DROP TRIGGER IF EXISTS test_hold ON knowledge.event_subscriptions")
      Repo.query!("DROP FUNCTION IF EXISTS knowledge.test_hold()")
      Repo.query!("DROP SEQUENCE IF EXISTS knowledge.test_held")
    end)

    Repo.query!("CREATE SEQUENCE IF NOT EXISTS knowledge.test_held")

    Repo.query!("""
    CREATE OR REPLACE FUNCTION knowledge.test_hold() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF position('xmin' in current_query()) > 0 AND nextval('knowledge.test_held') = 1
      THEN PERFORM pg_sleep(3); END IF;
      RETURN NULL;
    END $$
    """)

    Repo.query!("""
    CREATE TRIGGER test_hold BEFORE DELETE ON knowledge.event_subscriptions
    FOR EACH STATEMENT EXECUTE FUNCTION knowledge.test_hold()
    """)
  end

  defp wait_until_held(left \\ 500) do
    cond do
      Repo.query!("SELECT is_called FROM knowledge.test_held").rows == [[true]] ->
        :ok

      left == 0 ->
        flunk("the delivery never tried to remove the row")

      true ->
        Process.sleep(20)
        wait_until_held(left - 1)
    end
  end
end
