defmodule TejenteWeb.Mcp.DecideDryRunTest do
  # SPRINT-140: decide with dryRun over MCP.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Ingest.Application.RunImports
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias TejenteWeb.Test.WebHelpers

  @permissions ~w(
    knowledge.area.read
    knowledge.claim.read
    knowledge.claim.explore
    knowledge.claim.decide
    knowledge.graph.link
    knowledge.claim.propose
    knowledge.claim.ingest
    knowledge.workflow.read
    knowledge.workflow.write
  )

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @anchors "The wool is fixed with stainless steel anchors."

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("dry"), areas())
    token = member(network, "marta", :person, ["role:partner"], @permissions)
    other = member(network, "pedro", :person, [], @permissions)
    call = fn name, args -> call(port, token, network, name, args) end
    as_other = fn name, args -> call(port, other, network, name, args) end
    %{call: call, as_other: as_other, network: network, port: port}
  end

  defp publish(call, text) do
    %{body: %{"claimId" => id}} =
      call.("propose", %{
        "requestId" => unique("req"),
        "type" => "new",
        "area" => "projects",
        "text" => text,
        "source" => %{"location" => "drive://x", "excerpt" => text}
      })

    id
  end

  # a claim and one that depends on it
  defp chain(call) do
    base = publish(call, @wool)
    on_top = publish(call, @anchors)

    %{error?: false} =
      call.("link", %{
        "requestId" => unique("req"),
        "from" => on_top,
        "to" => base,
        "type" => "depends_on"
      })

    {base, on_top}
  end

  defp state(call, id), do: call.("get_claim", %{"id" => id}).body["state"]

  test "DE11 DE12 decide with dryRun says what it would do, and the same requestId then decides",
       %{call: call} do
    {base, on_top} = chain(call)
    args = %{"requestId" => unique("req"), "ids" => [base], "action" => "archive"}

    assert %{error?: false, body: %{"dryRun" => true, "results" => [simulated]}} =
             call.("decide", Map.put(args, "dryRun", true))

    assert %{
             "ok" => true,
             "needsReason" => true,
             "byArea" => [%{"area" => "projects", "claims" => 1}],
             "notice" => "There may be other claims affected that you cannot see."
           } = simulated

    assert "#{on_top} suspect" in simulated["effects"]
    assert state(call, base) == "active"
    assert state(call, on_top) == "active"

    assert %{error?: false, body: %{"results" => [decided]} = body} =
             call.("decide", Map.put(args, "reason", "Obsolete."))

    refute Map.has_key?(body, "dryRun")
    assert decided == Map.delete(simulated, "needsReason")
    assert state(call, base) == "archived"
  end

  test "DE14 a type that cannot be simulated gets the same answer whether it exists or not", %{
    call: call
  } do
    %{body: %{"versionId" => version}} =
      call.("workflow", %{
        "action" => "create",
        "requestId" => unique("req"),
        "area" => "projects",
        "name" => "Offers",
        "phases" => [
          %{
            "name" => "Draft",
            "responsible" => %{"person" => "marta"},
            "closes" => "The draft.",
            "workTitle" => "Draft the offer"
          }
        ]
      })

    answer = fn id ->
      %{error?: true, body: %{"error" => error}} =
        call.("decide", %{
          "requestId" => unique("req"),
          "ids" => [id],
          "action" => "approve",
          "dryRun" => true
        })

      {error["code"], String.replace(error["message"], id, "<id>")}
    end

    missing = "wfv_" <> Ecto.UUID.generate()
    assert {"invalid_input", _} = expected = answer.(version)
    assert answer.(missing) == expected

    for prefix <- ~w(skillv pointer ptrr areq) do
      assert answer.(prefix <> "_" <> Ecto.UUID.generate()) == expected
    end

    # nothing was decided: it is still there to approve
    assert %{body: %{"results" => [%{"ok" => true}]}} =
             call.("decide", %{
               "requestId" => unique("req"),
               "ids" => [version],
               "action" => "approve"
             })
  end

  test "DE20 dryRun with dropLinks is refused and the suggested links stay", %{
    call: call,
    network: network
  } do
    claim = fn text, links ->
      Map.merge(
        %{
          "text" => text,
          "excerpt" => text,
          "excerptFingerprint" => TargetKind.fingerprint(text)
        },
        links
      )
    end

    %{body: %{"status" => "queued"}} =
      call.("ingest", %{
        "requestId" => unique("req"),
        "area" => "projects",
        "mode" => "pre_extracted",
        "source" => %{"location" => "local://notes"},
        "claims" => [
          claim.(@wool, %{}),
          claim.(@anchors, %{"links" => [%{"to" => 0, "type" => "uses", "reason" => "Fixes."}]})
        ]
      })

    {:ok, _} = RunImports.run(WebHelpers.deps(network))

    proposals = fn ->
      call.("explore", %{"mode" => "to_review"}).body["proposals"]
      |> Map.new(&{&1["text"], &1})
    end

    %{@wool => wool, @anchors => anchors} = proposals.()
    assert [_] = anchors["links"]

    args = %{
      "requestId" => unique("req"),
      "ids" => [anchors["id"]],
      "action" => "approve",
      "dryRun" => true
    }

    assert %{error?: true, body: %{"error" => %{"code" => "invalid_input", "message" => message}}} =
             call.("decide", Map.put(args, "dropLinks", [wool["id"]]))

    assert message =~ "dryRun"
    assert proposals.()[@anchors]["links"] == anchors["links"]
    assert state(call, anchors["id"]) == "proposed"

    # an empty list drops nothing: it simulates
    assert %{error?: false, body: %{"dryRun" => true}} =
             call.("decide", Map.put(args, "dropLinks", []))

    assert state(call, anchors["id"]) == "proposed"
  end

  test "DE10 who may not decide gets the same error simulating as deciding", %{
    call: call,
    as_other: as_other,
    network: network,
    port: port
  } do
    {base, _} = chain(call)
    args = %{"ids" => [base], "action" => "renew"}
    both = fn tool -> Enum.map([true, false], &tool.(&1)) end

    [simulated, decided] =
      both.(fn dry ->
        as_other.("decide", Map.merge(args, %{"requestId" => unique("req"), "dryRun" => dry}))
      end)

    assert %{body: %{"results" => [%{"ok" => false, "error" => %{"code" => "forbidden"}}]}} =
             simulated

    assert simulated.body["results"] == decided.body["results"]

    reader = member(network, "eva", :person, [], ~w(knowledge.claim.read))

    [simulated, decided] =
      both.(fn dry ->
        call(
          port,
          reader,
          network,
          "decide",
          Map.merge(args, %{"requestId" => unique("req"), "dryRun" => dry})
        )
      end)

    assert simulated.error?
    assert simulated == decided
  end

  test "DE10 the schema takes a boolean dryRun and help explains it", %{call: call} do
    {base, _} = chain(call)

    assert %{error?: true, body: %{"message" => message}} =
             call.("decide", %{
               "requestId" => unique("req"),
               "ids" => [base],
               "action" => "renew",
               "dryRun" => "yes"
             })

    assert message =~ "$.dryRun: expected boolean"

    help = JSON.encode!(call.("help", %{"tool" => "decide"}).body)
    assert help =~ "dryRun"
    assert help =~ "alone"
  end
end
