defmodule TejenteWeb.Mcp.WorkflowEventsTest do
  # The MCP event `knowledge.workflow` (MC37): an agent follows the cases of an area, or one case, by poll,
  # stream and webhook, and never gets what it cannot see.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.Test.KeyHelpers

  @event "knowledge.workflow"
  @workflow_read "knowledge.workflow.read"
  @work_read "knowledge.work.read"
  @areas [%{"id" => "offers", "owner" => "role:partner", "policy" => %{"level" => "open"}}]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    forget_verifications()

    on_exit(fn ->
      stop_webhook_deliveries()
      forget_verifications()
    end)

    network = create_network(unique("wfe"), @areas)
    seed_roles(network, ["role:rescuer"])
    admin = member_permissions(true) ++ ["networks.area.manage"]

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"], admin, true),
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "ana" => member(network, "ana", :person, ["role:employee"])
    }

    tool = fn who, name, args ->
      result = call(port, Map.fetch!(tokens, who), network, name, args)
      assert %{error?: false, body: body} = result
      body
    end

    {:ok, port: port, network: network, tokens: tokens, tool: tool}
  end

  # the library limits the verifications of one host, which every module shares
  defp forget_verifications,
    do: :ets.match_delete(Phantom.Event.Webhook.Verified, {{:host, :_, :_}, :_, :_})

  # --- the workflow and its cases ----------------------------------------------

  defp phases do
    [
      %{
        "name" => "Draft",
        "responsible" => %{"person" => "marta"},
        "closes" => "A draft",
        "workTitle" => "Draft for {case}",
        "next" => "Review"
      },
      %{
        "name" => "Review",
        "responsible" => %{"person" => "marta"},
        "closes" => "A review",
        "workTitle" => "Review for {case}",
        "blockedExit" => "Rescue"
      },
      %{
        "name" => "Rescue",
        "responsible" => %{"role" => "role:rescuer"},
        "closes" => "The rescue",
        "workTitle" => "Rescue {case}"
      }
    ]
  end

  defp propose(ctx, who) do
    ctx.tool.(who, "workflow", %{
      "action" => "create",
      "requestId" => unique("req"),
      "area" => "offers",
      "name" => "Secret recipe",
      "phases" => phases()
    })
  end

  defp decide(ctx, created, action, extra \\ %{}) do
    args =
      Map.merge(
        %{"requestId" => unique("req"), "ids" => [created["versionId"]], "action" => action},
        extra
      )

    %{"results" => [%{"ok" => true}]} = ctx.tool.("marta", "decide", args)
  end

  defp workflow!(ctx) do
    created = propose(ctx, "marta")
    decide(ctx, created, "approve")
    created
  end

  defp start_case(ctx, name \\ "Client Acme") do
    ctx.tool.("marta", "workflow", %{
      "action" => "case-start",
      "requestId" => unique("req"),
      "area" => "offers",
      "name" => name
    })
  end

  defp close(ctx, work_id) do
    result =
      ctx.tool.("marta", "work", %{
        "action" => "close",
        "requestId" => unique("req"),
        "id" => work_id,
        "outcome" => "done",
        "reason" => "Ready."
      })

    result["case"]["nextWorkId"]
  end

  defp block(ctx, work_id) do
    for fields <- [%{"state" => "in_progress"}, %{"state" => "blocked", "reason" => "Too dear."}] do
      args = %{"action" => "update", "requestId" => unique("req"), "id" => work_id}
      ctx.tool.("marta", "work", Map.merge(args, fields))
    end
  end

  defp cancel(ctx, case_id) do
    ctx.tool.("marta", "workflow", %{
      "action" => "case-cancel",
      "requestId" => unique("req"),
      "id" => case_id,
      "reason" => "Client left."
    })
  end

  # --- the events --------------------------------------------------------------

  defp events(ctx, token, method, args, extra \\ %{}) do
    params = Map.merge(%{"name" => @event, "arguments" => args}, extra)
    rpc(ctx.port, token, ctx.network, method, params, %{"mcp-name" => @event}).message
  end

  defp poll(ctx, who, args, cursor) do
    assert %{"result" => result} =
             events(ctx, ctx.tokens[who], "events/poll", args, %{"cursor" => cursor})

    result
  end

  defp head(ctx), do: poll(ctx, "marta", %{"area" => "offers"}, nil)["cursor"]

  defp data(result), do: Enum.map(result["events"], & &1["data"])
  defp types(result), do: Enum.map(data(result), & &1["type"])

  defp secret, do: "whsec_" <> Base.encode64(:crypto.strong_rand_bytes(32))

  defp subscribe(ctx, token, args, url) do
    delivery = %{"mode" => "webhook", "url" => url, "secret" => secret()}
    events(ctx, token, "events/subscribe", args, %{"delivery" => delivery})
  end

  # the next post that is not a verification
  defp next_post(timeout \\ 10_000) do
    receive do
      {:post, body, _headers} ->
        case JSON.decode!(body) do
          %{"type" => "verification"} -> next_post(timeout)
          decoded -> decoded
        end
    after
      timeout -> :none
    end
  end

  defp names(ctx, token) do
    %{message: %{"result" => %{"events" => events}}} =
      rpc(ctx.port, token, ctx.network, "events/list")

    Enum.map(events, & &1["name"])
  end

  # --- tests -------------------------------------------------------------------

  test "MC37 is listed with exactly area or case, and its payload", ctx do
    %{message: %{"result" => %{"events" => events}}} =
      rpc(ctx.port, ctx.tokens["pedro"], ctx.network, "events/list")

    event = Enum.find(events, &(&1["name"] == @event))
    assert Enum.sort(event["delivery"]) == ~w(poll push webhook)
    assert Map.keys(event["inputSchema"]["properties"]) |> Enum.sort() == ~w(area case)
    assert event["inputSchema"]["additionalProperties"] == false

    for field <- ~w(type area workflow case phase summary),
        do: assert(Map.has_key?(event["payloadSchema"]["properties"], field), field)
  end

  test "MC37 following an area gives start, advance, block, stall, resume, end and cancel in order",
       ctx do
    cursor = head(ctx)
    workflow!(ctx)
    %{"caseId" => first, "workId" => draft} = start_case(ctx)
    review = close(ctx, draft)
    # nobody holds the role of the exit: the case stalls
    block(ctx, review)
    member(ctx.network, "rosa", :person, ["role:rescuer"])

    %{"workId" => rescue_work} =
      ctx.tool.("marta", "workflow", %{
        "action" => "case-resume",
        "requestId" => unique("req"),
        "id" => first
      })

    close(ctx, rescue_work)
    %{"caseId" => second} = start_case(ctx)
    cancel(ctx, second)

    result = poll(ctx, "pedro", %{"area" => "offers"}, cursor)

    assert Enum.map(data(result), &{&1["type"], &1["phase"], &1["case"]}) == [
             {"WorkflowProposed", nil, nil},
             {"WorkflowApproved", nil, nil},
             {"CaseStarted", "Draft", first},
             {"CaseAdvanced", "Review", first},
             {"CaseBlocked", "Review", first},
             {"CaseStalled", "Rescue", first},
             {"CaseResumed", "Rescue", first},
             {"CaseFinished", "Rescue", first},
             {"CaseStarted", "Draft", second},
             {"CaseCancelled", "Draft", second}
           ]

    assert [%{"area" => "offers", "workflow" => workflow} = proposed | _] = data(result)
    assert workflow =~ "workflow_"
    assert Map.keys(proposed) |> Enum.sort() == ~w(area summary type workflow)

    assert Enum.at(data(result), 2) |> Map.keys() |> Enum.sort() ==
             ~w(area case phase summary type workflow)

    assert Enum.all?(result["events"], & &1["timestamp"])
    assert result["hasMore"] == false
    text = JSON.encode!(result)
    for word <- ["Too dear", "Acme", "Secret recipe", "Client left"], do: refute(text =~ word)
  end

  test "WF65 a case moved to a new version reaches the event with no name or text", ctx do
    created = workflow!(ctx)
    %{"caseId" => id} = start_case(ctx)

    revised =
      ctx.tool.("marta", "workflow", %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => created["workflowId"],
        "name" => "Secret second recipe",
        "phases" => phases()
      })

    decide(ctx, revised, "approve")
    cursor = head(ctx)

    %{"status" => "upgraded"} =
      ctx.tool.("marta", "workflow", %{
        "action" => "case-upgrade",
        "requestId" => unique("req"),
        "id" => id
      })

    result = poll(ctx, "pedro", %{"case" => id}, cursor)

    assert [%{"type" => "CaseUpgraded", "case" => ^id, "phase" => "Draft"} = upgraded] =
             data(result)

    assert Map.keys(upgraded) |> Enum.sort() == ~w(area case phase summary type workflow)
    text = JSON.encode!(result)
    for word <- ["Acme", "Secret second recipe", "Draft for"], do: refute(text =~ word)
  end

  test "MC37 following a case gives only what happens to that case", ctx do
    workflow!(ctx)
    cursor = head(ctx)
    %{"caseId" => first, "workId" => draft} = start_case(ctx)
    %{"caseId" => second} = start_case(ctx)
    close(ctx, draft)

    result = poll(ctx, "pedro", %{"case" => first}, cursor)
    assert types(result) == ~w(CaseStarted CaseAdvanced)
    assert Enum.all?(data(result), &(&1["case"] == first))
    assert types(poll(ctx, "pedro", %{"case" => second}, cursor)) == ~w(CaseStarted)
  end

  test "MC37 a stream gives the changes of a case", ctx do
    workflow!(ctx)
    %{"caseId" => case_id, "workId" => draft} = start_case(ctx)

    stream =
      open_stream(ctx.port, ctx.tokens["pedro"], ctx.network, @event, %{"case" => case_id})

    {{"notifications/events/active", _}, stream} = next_notification(stream, 3_000)
    close(ctx, draft)

    assert {{"notifications/events/event", params}, stream} = next_notification(stream, 5_000)

    assert %{"data" => %{"type" => "CaseAdvanced", "case" => ^case_id}} =
             params["event"] || params

    close_stream(stream)
  end

  test "MC37 a webhook posts when the case changes phase", ctx do
    workflow!(ctx)
    %{"caseId" => case_id, "workId" => draft} = start_case(ctx)

    assert %{"result" => %{"id" => _}} =
             subscribe(ctx, ctx.tokens["pedro"], %{"case" => case_id}, start_receiver(self()))

    close(ctx, draft)

    assert %{"name" => @event, "data" => %{"type" => "CaseAdvanced", "phase" => "Review"}} =
             next_post()

    assert next_post(1_000) == :none
  end

  test "MC37 without the area an existing case and an invented one get the same answer", ctx do
    workflow!(ctx)
    %{"caseId" => case_id} = start_case(ctx)
    restrict_area(ctx)
    invented = "case_" <> Ecto.UUID.generate()

    for target <- [case_id, invented] do
      args = %{"case" => target}
      poll = events(ctx, ctx.tokens["pedro"], "events/poll", args, %{"cursor" => "0"})
      stream = events(ctx, ctx.tokens["pedro"], "events/stream", args, %{"cursor" => "0"})
      subscribed = subscribe(ctx, ctx.tokens["pedro"], args, start_receiver(self()))

      assert %{"error" => error} = poll
      assert %{"error" => ^error} = stream
      assert %{"error" => ^error} = subscribed
      Process.put({:answer, target}, {error, poll, stream, subscribed})
    end

    assert Process.get({:answer, case_id}) == Process.get({:answer, invented})

    assert %{"error" => _} =
             events(ctx, ctx.tokens["pedro"], "events/poll", %{"area" => "offers"})
  end

  test "MC37 losing the area ends a live webhook", ctx do
    workflow!(ctx)

    assert %{"result" => %{"id" => _}} =
             subscribe(ctx, ctx.tokens["pedro"], %{"area" => "offers"}, start_receiver(self()))

    stream =
      open_stream(ctx.port, ctx.tokens["pedro"], ctx.network, @event, %{"area" => "offers"})

    {{"notifications/events/active", _}, stream} = next_notification(stream, 3_000)
    start_case(ctx)
    assert %{"data" => %{"type" => "CaseStarted"}} = next_post()
    assert {{"notifications/events/event", _}, stream} = next_notification(stream, 5_000)

    restrict_area(ctx)

    assert %{"type" => "terminated"} = next_post()
    assert_ended_stream(stream)
    start_case(ctx)
    assert next_post(1_000) == :none
  end

  # heartbeats aside, the next thing a stream says once it may no longer read is that it ends
  defp assert_ended_stream(stream) do
    case next_notification(stream, 5_000) do
      {{"notifications/events/heartbeat", _}, stream} -> assert_ended_stream(stream)
      {{method, _}, stream} -> assert_terminated(method, stream)
      {other, _} -> flunk("the stream did not end: #{inspect(other)}")
    end
  end

  defp assert_terminated(method, stream) do
    assert method == "notifications/events/terminated"
    close_stream(stream)
  end

  defp restrict_area(ctx) do
    ctx.tool.("marta", "manage_areas", %{
      "action" => "update",
      "areaId" => "offers",
      "policy" => %{"defaultVisibility" => "role:partner"}
    })
  end

  test "WF38 a member who cannot see a pending version is told neither its proposal nor its rejection",
       ctx do
    cursor = head(ctx)
    created = propose(ctx, "ana")
    assert types(poll(ctx, "ana", %{"area" => "offers"}, cursor)) == ["WorkflowProposed"]
    assert poll(ctx, "pedro", %{"area" => "offers"}, cursor)["events"] == []

    decide(ctx, created, "reject", %{"reason" => "Not yet."})

    assert types(poll(ctx, "ana", %{"area" => "offers"}, cursor)) ==
             ~w(WorkflowProposed WorkflowRejected)

    assert poll(ctx, "pedro", %{"area" => "offers"}, cursor)["events"] == []
  end

  test "WF38 nor is a pending change of an approved workflow told to who cannot see it", ctx do
    created = workflow!(ctx)
    cursor = head(ctx)

    pending =
      ctx.tool.("ana", "workflow", %{
        "action" => "update",
        "requestId" => unique("req"),
        "id" => created["workflowId"],
        "name" => "Another recipe"
      })

    assert types(poll(ctx, "ana", %{"area" => "offers"}, cursor)) == ["WorkflowProposed"]
    assert poll(ctx, "pedro", %{"area" => "offers"}, cursor)["events"] == []

    decide(ctx, pending, "reject", %{"reason" => "Not yet."})

    assert types(poll(ctx, "marta", %{"area" => "offers"}, cursor)) ==
             ~w(WorkflowProposed WorkflowRejected)

    assert poll(ctx, "pedro", %{"area" => "offers"}, cursor)["events"] == []
  end

  test "MC37 neither area nor case, or both, is refused", ctx do
    workflow!(ctx)
    %{"caseId" => case_id} = start_case(ctx)

    for args <- [%{}, %{"area" => "offers", "case" => case_id}, %{"claim" => "claim_x"}] do
      token = ctx.tokens["pedro"]
      assert %{"error" => _} = events(ctx, token, "events/poll", args), inspect(args)
      assert %{"error" => _} = events(ctx, token, "events/stream", args), inspect(args)

      assert %{"error" => _} = subscribe(ctx, token, args, start_receiver(self())),
             inspect(args)
    end
  end

  test "MC37 a key without one of the two permissions neither sees nor follows it", ctx do
    for missing <- [@workflow_read, @work_read] do
      actor = "no-" <> String.replace(missing, ".", "-")
      token = member(ctx.network, actor, :person, [], member_permissions() -- [missing])
      args = %{"area" => "offers"}

      refute @event in names(ctx, token)
      assert "knowledge.change" in names(ctx, token)
      assert %{"error" => _} = events(ctx, token, "events/poll", args)
      assert %{"error" => _} = events(ctx, token, "events/stream", args)
      assert %{"error" => _} = subscribe(ctx, token, args, start_receiver(self()))
    end

    assert @event in names(ctx, ctx.tokens["pedro"])
  end

  for permission <- [@workflow_read, @work_read] do
    test "MC36 MC37 a webhook ends when its key loses #{permission}", ctx do
      workflow!(ctx)
      user = KeyHelpers.person(ctx.network, "luz")
      key = KeyHelpers.new_key(user, ctx.network)

      assert %{"result" => %{"id" => _}} =
               subscribe(ctx, key.token, %{"area" => "offers"}, start_receiver(self()))

      start_case(ctx)
      assert %{"data" => %{"type" => "CaseStarted"}} = next_post()

      KeyHelpers.take_away(key, unquote(permission))

      assert %{"type" => "terminated"} = next_post()
      start_case(ctx)
      assert next_post(1_000) == :none
    end
  end
end
