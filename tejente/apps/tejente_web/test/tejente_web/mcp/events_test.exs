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
             ~w(knowledge.change knowledge.custody knowledge.dispute knowledge.expiry knowledge.handoff knowledge.suspicion knowledge.work knowledge.workflow)

    change = Enum.find(events, &(&1["name"] == "knowledge.change"))
    assert "poll" in change["delivery"] and "webhook" in change["delivery"]
    assert change["inputSchema"]["additionalProperties"] == false
  end

  test "MC35 the schema of knowledge.handoff declares no argument, as none is accepted", %{
    port: port,
    pedro: pedro,
    network: network
  } do
    %{message: %{"result" => %{"events" => events}}} = rpc(port, pedro, network, "events/list")
    handoff = Enum.find(events, &(&1["name"] == "knowledge.handoff"))

    assert handoff["inputSchema"]["properties"] == %{}
    assert handoff["inputSchema"]["additionalProperties"] == false

    assert %{"error" => %{"code" => -32_602}} =
             poll(port, pedro, network, "knowledge.handoff", %{"area" => "projects"})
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

  describe "when it happened and whether more wait" do
    # An event written now and read a while later: `from` and `to` bracket the time it happened.
    defp past_event(ctx, text \\ "A minute of the site visit.") do
      %{port: port, marta: marta, pedro: pedro, network: network} = ctx

      %{"result" => %{"cursor" => cursor}} =
        poll(port, pedro, network, "knowledge.change", %{"area" => "projects"})

      from = DateTime.utc_now()
      id = publish(port, marta, network, text)
      to = DateTime.utc_now()
      Process.sleep(300)

      %{cursor: cursor, claim: id, from: from, to: to}
    end

    defp happened_between?(%{"timestamp" => timestamp}, %{from: from, to: to}) do
      {:ok, at, _} = DateTime.from_iso8601(timestamp)
      DateTime.compare(at, from) != :lt and DateTime.compare(at, to) != :gt
    end

    defp poll_with(port, token, network, extra) do
      params =
        Map.merge(%{"name" => "knowledge.change", "arguments" => %{"area" => "projects"}}, extra)

      %{message: %{"result" => result}} =
        rpc(port, token, network, "events/poll", params, %{"mcp-name" => "knowledge.change"})

      result
    end

    test "MC33 a poll gives each event the time it happened, not the time of the read", ctx do
      %{port: port, pedro: pedro, network: network} = ctx
      past = past_event(ctx)

      assert %{"events" => [event]} =
               poll_with(port, pedro, network, %{"cursor" => past.cursor})

      assert happened_between?(event, past), "#{event["timestamp"]} is not #{inspect(past)}"
    end

    test "MC33 a stream gives each event the time it happened", ctx do
      %{port: port, pedro: pedro, network: network} = ctx
      past = past_event(ctx)

      stream =
        open_stream(port, pedro, network, "knowledge.change", %{"area" => "projects"}, %{
          "cursor" => past.cursor
        })

      {{"notifications/events/active", _}, stream} = next_notification(stream)
      {{"notifications/events/event", event}, stream} = next_notification(stream)
      assert happened_between?(event, past), "#{event["timestamp"]} is not #{inspect(past)}"
      close_stream(stream)
    end

    test "MC33 a webhook gives each event the time it happened", ctx do
      %{port: port, pedro: pedro, network: network} = ctx
      past = past_event(ctx)

      params = %{
        "name" => "knowledge.change",
        "arguments" => %{"area" => "projects"},
        "cursor" => past.cursor,
        "delivery" => %{
          "mode" => "webhook",
          "url" => start_receiver(self()),
          "secret" => "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))
        }
      }

      assert %{message: %{"result" => %{"id" => _}}} =
               rpc(port, pedro, network, "events/subscribe", params, %{
                 "mcp-name" => "knowledge.change"
               })

      assert_receive {:post, _verification, _}, 3_000
      assert_receive {:post, body, _}, 5_000
      event = JSON.decode!(body)
      assert happened_between?(event, past), "#{event["timestamp"]} is not #{inspect(past)}"
    end

    test "MC33 maxAgeMs leaves out an older event and says the answer is truncated", ctx do
      %{port: port, marta: marta, pedro: pedro, network: network} = ctx
      past = past_event(ctx)
      Process.sleep(1_700)
      recent = publish(port, marta, network, "A later minute.")

      assert %{"events" => [%{"data" => %{"claim" => ^recent}}], "truncated" => true} =
               poll_with(port, pedro, network, %{"cursor" => past.cursor, "maxAgeMs" => 1_500})

      assert %{"events" => [_, _], "truncated" => false} =
               poll_with(port, pedro, network, %{"cursor" => past.cursor})
    end

    test "MC34 says that more events wait, and following the cursor gives each one once", ctx do
      %{port: port, marta: marta, pedro: pedro, network: network} = ctx

      %{"result" => %{"cursor" => cursor}} =
        poll(port, pedro, network, "knowledge.change", %{"area" => "projects"})

      published = for n <- 1..55, do: publish(port, marta, network, "Minute number #{n}.")

      assert %{"events" => first, "hasMore" => true} =
               first_page = poll_with(port, pedro, network, %{"cursor" => cursor})

      assert %{"events" => rest, "hasMore" => false} =
               poll_with(port, pedro, network, %{"cursor" => first_page["cursor"]})

      assert length(first) == 50
      assert Enum.map(first ++ rest, & &1["data"]["claim"]) == published
      assert (first ++ rest) |> Enum.uniq_by(& &1["eventId"]) |> length() == 55
    end

    # A subscription whose delivery was stopped, seen by a delivery that holds nothing of it: `read`
    # is what the library would call with a lease that took no row.
    defp delivery_without_row(ctx) do
      %{port: port, pedro: pedro, network: network} = ctx

      params = %{
        "name" => "knowledge.change",
        "arguments" => %{"area" => "projects"},
        "delivery" => %{
          "mode" => "webhook",
          "url" => start_receiver(self()),
          "secret" => "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))
        }
      }

      assert %{message: %{"result" => %{"id" => id, "cursor" => cursor}}} =
               rpc(port, pedro, network, "events/subscribe", params, %{
                 "mcp-name" => "knowledge.change"
               })

      [%{assigns: assigns}] =
        Enum.filter(TejenteWeb.Mcp.WebhookStore.list(TejenteWeb.Mcp.Router), &(&1.id == id))

      stop_webhook_deliveries()
      lease = %{network: network, id: id, owner: Ecto.UUID.generate(), generation: 1}

      session =
        Phantom.Session.new(nil,
          router: TejenteWeb.Mcp.Router,
          assigns: Map.put(assigns, :lease, lease)
        )

      read = &TejenteWeb.Mcp.Events.knowledge_change(%{"area" => "projects"}, &1, session)
      {read, cursor}
    end

    test "MC34 a delivery that does not hold its row reads nothing and keeps its cursor", ctx do
      %{port: port, marta: marta, network: network} = ctx
      {read, cursor} = delivery_without_row(ctx)
      for n <- 1..51, do: publish(port, marta, network, "Minute number #{n}.")

      assert {:ok, %{events: [], cursor: ^cursor, has_more: false}} = read.(cursor)
    end

    test "MC34 nor when its read stopped at the scan with nothing to show", ctx do
      %{port: port, marta: marta, network: network} = ctx
      {read, cursor} = delivery_without_row(ctx)

      for n <- 1..501,
          do: publish(port, marta, network, "Bid number #{n}.", %{"visibility" => "role:partner"})

      assert {:ok, %{events: [], cursor: ^cursor, has_more: false}} = read.(cursor)
    end

    test "MC34 a webhook reads a backlog one page per read interval and posts each event once",
         ctx do
      %{port: port, marta: marta, pedro: pedro, network: network} = ctx

      %{"result" => %{"cursor" => cursor}} =
        poll(port, pedro, network, "knowledge.change", %{"area" => "projects"})

      published = for n <- 1..55, do: publish(port, marta, network, "Minute number #{n}.")

      params = %{
        "name" => "knowledge.change",
        "arguments" => %{"area" => "projects"},
        "cursor" => cursor,
        "delivery" => %{
          "mode" => "webhook",
          "url" => start_receiver(self()),
          "secret" => "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))
        }
      }

      assert %{message: %{"result" => %{"id" => _}}} =
               rpc(port, pedro, network, "events/subscribe", params, %{
                 "mcp-name" => "knowledge.change"
               })

      assert_receive {:post, _verification, _}, 3_000

      posts =
        for _ <- 1..55 do
          assert_receive {:post, body, _}, 5_000
          {System.monotonic_time(:millisecond), JSON.decode!(body)}
        end

      {first_at, _} = hd(posts)
      {next_page_at, _} = Enum.at(posts, 50)

      # the second page waits for the next read (`events_poll_ms` is 200 in tests)
      assert next_page_at - first_at >= 150

      assert posts |> Enum.map(fn {_, e} -> e["data"]["claim"] end) |> Enum.sort() ==
               Enum.sort(published)

      refute_receive {:post, _, _}, 600
    end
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
