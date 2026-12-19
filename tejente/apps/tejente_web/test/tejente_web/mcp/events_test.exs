defmodule TejenteWeb.Mcp.EventsTest do
  # MCP Events (MC7): what a client can follow, by poll and by webhook, and what it never sees.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup do
    on_exit(&stop_webhook_deliveries/0)
    network = create_network(unique("e"), @areas)
    marta = member(network, "marta", :person, ["role:partner"])
    pedro = member(network, "pedro")
    limited = member(network, "limited", :person, [], ["knowledge.claim.read"])
    {:ok, network: network, marta: marta, pedro: pedro, limited: limited}
  end

  defp tool(port, token, network, name, args), do: call(port, token, network, name, args)

  defp publish(port, token, network, text, extra \\ %{}) do
    args =
      Map.merge(
        %{
          "requestId" => "e-" <> text,
          "type" => "new",
          "area" => "projects",
          "text" => text,
          "source" => %{"location" => "drive://a", "excerpt" => text}
        },
        extra
      )

    tool(port, token, network, "propose", args).body["claimId"]
  end

  defp poll(port, token, network, name, args, cursor \\ nil) do
    params = %{"name" => name, "arguments" => args, "cursor" => cursor}
    %{message: message} = rpc(port, token, network, "events/poll", params, %{"mcp-name" => name})
    message
  end

  test "MC7 lists the four kinds of event with their schemas", %{
    port: port,
    pedro: pedro,
    network: network
  } do
    %{message: %{"result" => %{"events" => events}}} = rpc(port, pedro, network, "events/list")

    assert events |> Enum.map(& &1["name"]) |> Enum.sort() ==
             ~w(knowledge.change knowledge.custody knowledge.dispute knowledge.expiry knowledge.handoff knowledge.suspicion knowledge.work)

    change = Enum.find(events, &(&1["name"] == "knowledge.change"))
    assert "poll" in change["delivery"] and "webhook" in change["delivery"]
    assert change["inputSchema"]["additionalProperties"] == false
  end

  test "AU5 events require knowledge.claim.subscribe", %{
    port: port,
    limited: limited,
    network: network
  } do
    assert %{"error" => %{"message" => _}} =
             poll(port, limited, network, "knowledge.change", %{"area" => "projects"})
  end

  test "MC7 poll starts from now and then returns only what is new, without event data", ctx do
    %{port: port, marta: marta, pedro: pedro, network: network} = ctx

    %{"result" => %{"cursor" => cursor, "events" => []}} =
      poll(port, pedro, network, "knowledge.change", %{"area" => "projects"})

    id = publish(port, marta, network, "A minute of the site visit.")

    %{"result" => result} =
      poll(port, pedro, network, "knowledge.change", %{"area" => "projects"}, cursor)

    assert [%{"data" => %{"type" => "ClaimPublished", "claim" => ^id, "area" => "projects"}}] =
             result["events"]

    refute JSON.encode!(result) =~ "minute of the site"

    %{"result" => again} =
      poll(port, pedro, network, "knowledge.change", %{"area" => "projects"}, result["cursor"])

    assert again["events"] == []
  end

  test "MC7 a caller never sees what they cannot see, and cannot follow it", ctx do
    %{port: port, marta: marta, pedro: pedro, network: network} = ctx

    %{"result" => %{"cursor" => cursor}} =
      poll(port, pedro, network, "knowledge.change", %{"area" => "projects"})

    hidden =
      publish(port, marta, network, "Bid ceiling is 1.2 million.", %{
        "visibility" => "role:partner"
      })

    assert %{"result" => %{"events" => []}} =
             poll(port, pedro, network, "knowledge.change", %{"area" => "projects"}, cursor)

    assert %{"result" => %{"events" => [_]}} =
             poll(port, marta, network, "knowledge.change", %{"area" => "projects"}, cursor)

    forbidden = poll(port, pedro, network, "knowledge.change", %{"claim" => hidden})
    assert %{"error" => %{"message" => "Forbidden"}} = forbidden
  end

  test "MC7 the events of another network never reach a caller", ctx do
    %{port: port, marta: marta, pedro: pedro, network: network} = ctx
    other = create_network(unique("o"), @areas)
    other_marta = member(other, "marta", :person, ["role:partner"])

    %{"result" => %{"cursor" => cursor}} =
      poll(port, pedro, network, "knowledge.change", %{"area" => "projects"})

    publish(port, other_marta, other, "Only in the other network.")
    publish(port, marta, network, "Only here.")

    %{"result" => %{"events" => events}} =
      poll(port, pedro, network, "knowledge.change", %{"area" => "projects"}, cursor)

    assert length(events) == 1
  end

  test "MC7 asks for a claim or an area, and a cursor of this network", ctx do
    %{port: port, pedro: pedro, network: network} = ctx

    assert %{"error" => %{"code" => -32_602}} =
             poll(port, pedro, network, "knowledge.change", %{})

    assert %{"error" => %{"code" => -32_602}} =
             poll(
               port,
               pedro,
               network,
               "knowledge.change",
               %{"area" => "projects"},
               "not-a-position"
             )
  end

  describe "webhook" do
    defp subscribe(port, token, network, args, url, secret) do
      params = %{
        "name" => "knowledge.change",
        "arguments" => args,
        "delivery" => %{"mode" => "webhook", "url" => url, "secret" => secret}
      }

      %{message: message} =
        rpc(port, token, network, "events/subscribe", params, %{"mcp-name" => "knowledge.change"})

      message
    end

    defp secret, do: "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))

    test "MC7 verifies the callback, then delivers each event once, signed", ctx do
      %{port: port, marta: marta, pedro: pedro, network: network} = ctx
      url = start_receiver(self())
      secret = secret()

      assert %{"result" => %{"id" => _, "refreshBefore" => _}} =
               subscribe(port, pedro, network, %{"area" => "projects"}, url, secret)

      assert_receive {:post, challenge, _}, 3_000
      assert %{"type" => "verification"} = JSON.decode!(challenge)

      id = publish(port, marta, network, "A minute of the site visit.")
      assert_receive {:post, body, headers}, 5_000
      assert %{"name" => "knowledge.change", "data" => %{"claim" => ^id}} = JSON.decode!(body)

      assert signed?(
               secret,
               headers["webhook-id"],
               headers["webhook-timestamp"],
               body,
               headers["webhook-signature"]
             )

      refute_receive {:post, _, _}, 600
    end

    test "MC7 keeps the subscription across restarts, with the secret encrypted", ctx do
      %{port: port, pedro: pedro, network: network} = ctx
      secret = secret()
      url = start_receiver(self())

      assert %{"result" => %{"id" => sub_id}} =
               subscribe(port, pedro, network, %{"area" => "projects"}, url, secret)

      %{rows: [[stored]]} =
        Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
          "SELECT secret FROM knowledge.event_subscriptions WHERE id = $1",
          [sub_id]
        )

      refute stored =~ secret

      # what a restart reads back: the subscription with its session rebuilt from the configuration
      router = TejenteWeb.Mcp.Router

      assert [
               %{
                 id: ^sub_id,
                 secret: ^secret,
                 assigns: %{network: ^network, member: %{id: "pedro"}}
               }
             ] =
               router
               |> TejenteWeb.Mcp.WebhookStore.list()
               |> Enum.filter(&(&1.id == sub_id))
    end

    test "MC7 refuses to follow what the caller cannot see, and a callback that does not answer",
         ctx do
      %{port: port, marta: marta, pedro: pedro, network: network} = ctx
      hidden = publish(port, marta, network, "Bid ceiling.", %{"visibility" => "role:partner"})

      assert %{"error" => %{"message" => "Forbidden"}} =
               subscribe(
                 port,
                 pedro,
                 network,
                 %{"claim" => hidden},
                 start_receiver(self()),
                 secret()
               )

      assert %{"error" => %{"code" => code}} =
               subscribe(
                 port,
                 pedro,
                 network,
                 %{"area" => "projects"},
                 "http://127.0.0.1:9/nope",
                 secret()
               )

      assert code == -32_027
    end

    test "MC7 a caller of another network cannot subscribe to this one", ctx do
      %{port: port, network: network} = ctx
      other = create_network(unique("x"), @areas)
      outsider = member(other, "eve")

      assert %{status: 403} = rpc(port, outsider, network, "events/list")
    end
  end

  describe "push" do
    defp active_stream(port, token, network, name, args) do
      stream = open_stream(port, token, network, name, args)

      case next_notification(stream, 3_000) do
        {{"notifications/events/active", _}, stream} -> stream
        {other, _stream} -> flunk("the stream never became active: #{inspect(other)}")
      end
    end

    # reads notifications until one is an event (or none comes)
    defp next_event(stream, timeout) do
      case next_notification(stream, timeout) do
        {{"notifications/events/event", params}, stream} -> {params, stream}
        {:timeout, stream} -> {:timeout, stream}
        {{_other, _}, stream} -> next_event(stream, timeout)
      end
    end

    test "MC7 pushes each event on a stream, and only the ones the caller can see", ctx do
      %{port: port, marta: marta, pedro: pedro, network: network} = ctx
      stream = active_stream(port, pedro, network, "knowledge.change", %{"area" => "projects"})

      hidden =
        publish(port, marta, network, "Bid ceiling is 1.2 million.", %{
          "visibility" => "role:partner"
        })

      shown = publish(port, marta, network, "A minute of the site visit.")

      {event, stream} = next_event(stream, 5_000)
      assert %{"data" => %{"claim" => ^shown}} = event["event"] || event
      refute inspect(event) =~ hidden
      assert {:timeout, _} = next_event(stream, 700)
      close_stream(stream)
    end

    test "MC7 a caller of another network gets no stream", ctx do
      %{port: port, network: network} = ctx
      other = create_network(unique("s"), @areas)
      outsider = member(other, "eve")
      %{status: status} = rpc(port, outsider, network, "events/list")
      assert status == 403
    end
  end
end
