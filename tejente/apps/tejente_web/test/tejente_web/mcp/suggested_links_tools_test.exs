defmodule TejenteWeb.Mcp.SuggestedLinksToolsTest do
  # The links of an ingest through MCP (IN16, IN17): `pre_extracted` claims bring their links,
  # `explore to_review` and `get_claim` show them, `decide` drops some while approving.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Ingest.Application.RunImports
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias TejenteWeb.Test.WebHelpers

  @owner_permissions ~w(
    knowledge.area.read
    knowledge.claim.read
    knowledge.claim.explore
    knowledge.claim.decide
    knowledge.claim.propose
    knowledge.claim.ingest
  )

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @anchors "The wool is fixed with stainless steel anchors."

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("links"), areas())
    token = member(network, "marta", :person, ["role:partner"], @owner_permissions)
    call = fn name, args -> call(port, token, network, name, args) end
    {:ok, call: call, network: network}
  end

  defp claim(text, links \\ []) do
    base = %{
      "text" => text,
      "excerpt" => text,
      "excerptFingerprint" => TargetKind.fingerprint(text)
    }

    if links == [], do: base, else: Map.put(base, "links", links)
  end

  defp ingest(call, claims) do
    call.("ingest", %{
      "requestId" => unique("req"),
      "area" => "projects",
      "mode" => "pre_extracted",
      "source" => %{"location" => "local://notes"},
      "claims" => claims
    })
  end

  # The two proposals of an import whose second claim uses the first, as `to_review` lists them.
  defp imported(%{call: call, network: network}) do
    assert %{error?: false, body: %{"status" => "queued"}} =
             ingest(call, [
               claim(@wool),
               claim(@anchors, [%{"to" => 0, "type" => "uses", "reason" => "Fixes the wool."}])
             ])

    {:ok, _} = RunImports.run(WebHelpers.deps(network))

    %{body: %{"proposals" => proposals}} = call.("explore", %{"mode" => "to_review"})
    by_text = Map.new(proposals, &{&1["text"], &1})
    {by_text[@wool], by_text[@anchors]}
  end

  test "IN17 a pre_extracted claim brings its link and to_review shows it", ctx do
    {wool, anchors} = imported(ctx)

    assert wool["links"] == []

    assert [%{"to" => to, "text" => @wool, "type" => "uses", "reason" => "Fixes the wool."}] =
             anchors["links"]

    assert to == wool["id"]
  end

  test "IN16 get_claim reads the links of a proposal", %{call: call} = ctx do
    {wool, anchors} = imported(ctx)

    assert %{body: %{"links" => [%{"to" => to, "type" => "uses"}]}} =
             call.("get_claim", %{"id" => anchors["id"]})

    assert to == wool["id"]
  end

  test "IN16 decide drops the links named in dropLinks and then approves", %{call: call} = ctx do
    {wool, anchors} = imported(ctx)

    assert %{error?: false, body: %{"results" => [%{"ok" => true}]}} =
             call.("decide", %{
               "requestId" => unique("req"),
               "ids" => [anchors["id"]],
               "action" => "approve",
               "dropLinks" => [wool["id"]]
             })

    assert %{body: %{"state" => "active"}} = call.("get_claim", %{"id" => anchors["id"]})
    %{body: %{"proposals" => proposals}} = call.("explore", %{"mode" => "to_review"})
    assert Enum.map(proposals, & &1["id"]) == [wool["id"]]
  end

  test "IN16 dropLinks needs one proposal and an approval, and changes nothing otherwise",
       %{call: call} = ctx do
    {wool, anchors} = imported(ctx)

    for args <- [
          %{"ids" => [wool["id"], anchors["id"]], "action" => "approve"},
          %{"ids" => [anchors["id"]], "action" => "reject", "reason" => "No."}
        ] do
      assert %{error?: true, body: %{"error" => %{"code" => "invalid_input"}}} =
               call.(
                 "decide",
                 Map.merge(args, %{"requestId" => unique("req"), "dropLinks" => [wool["id"]]})
               )
    end

    assert %{body: %{"state" => "proposed"}} = call.("get_claim", %{"id" => anchors["id"]})
  end

  test "IN17 a link that points nowhere is refused, and so is a type that is not linkable",
       %{call: call} do
    for link <- [
          %{"to" => 7, "type" => "uses"},
          %{"to" => 0, "type" => "uses"},
          %{"to" => "claim_404", "type" => "uses"},
          %{"to" => 1, "type" => "translates"}
        ] do
      # The schema refuses a type that is not linkable; the rest the core refuses with a violation.
      case ingest(call, [claim(@wool, [link]), claim(@anchors)]) do
        %{error?: true} -> :ok
        %{body: %{"status" => "rejected", "violations" => [_ | _]}} -> :ok
      end
    end
  end
end
