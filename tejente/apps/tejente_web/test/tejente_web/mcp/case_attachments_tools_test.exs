defmodule TejenteWeb.Mcp.CaseAttachmentsToolsTest do
  # WF69–WF76 (ADR-132) over MCP, in a network of simulation this test creates: what a key is told of what
  # hangs from a case, and `case-detach`.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [%{"id" => "offers", "owner" => "role:partner", "policy" => %{"level" => "open"}}]

  # the permission that names each type; `work.read` is what `case-get` itself asks for
  @by_type %{
    "claim" => "knowledge.claim.read",
    "document" => "knowledge.document.read",
    "pointer" => "knowledge.pointer.read",
    "gap" => "knowledge.claim.explore",
    "entity" => "knowledge.entity.read"
  }

  @titles %{
    "claim" => "Offers are valid for thirty days.",
    "document" => "Price list of the year",
    "pointer" => "Balance of offers",
    "work" => "Call the client",
    "gap" => "Who signs the offers?",
    "entity" => "Offers ledger"
  }

  @base ~w(knowledge.workflow.read knowledge.work.read knowledge.work.write)

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("hang"), @areas)

    tokens =
      Map.merge(
        %{
          "marta" => member(network, "marta", :person, ["role:partner"]),
          "pedro" => member(network, "pedro", :person, ["role:employee"]),
          "bare" => member(network, "bare", :person, ["role:employee"], @base),
          "reader" =>
            member(network, "reader", :person, ["role:employee"], [
              "knowledge.workflow.read",
              "knowledge.work.read"
            ])
        },
        # one member for each type, whose key holds every permission but that one
        Map.new(@by_type, fn {type, permission} ->
          permissions = @base ++ (Map.values(@by_type) -- [permission])
          name = "no-#{type}"
          {name, member(network, name, :person, ["role:employee"], permissions)}
        end)
      )

    tool = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, tool: tool}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => error}} = result
    error
  end

  # marta creates a case and one thing of each type; returns `{case_id, %{type => id}}`
  defp world(tool) do
    as = fn name, args ->
      ok(tool.("marta", name, Map.put(args, "requestId", unique("r"))))
    end

    workflow =
      as.("workflow", %{
        "action" => "create",
        "area" => "offers",
        "name" => "Proposals",
        "phases" => [
          %{
            "name" => "Draft",
            "responsible" => %{"person" => "marta"},
            "closes" => "A draft",
            "workTitle" => "Draft {case}"
          }
        ]
      })

    as.("decide", %{"ids" => [workflow["versionId"]], "action" => "approve"})
    started = as.("workflow", %{"action" => "case-start", "area" => "offers", "name" => "Acme"})

    claim =
      as.("propose", %{
        "type" => "new",
        "area" => "offers",
        "text" => @titles["claim"],
        "source" => %{"location" => "drive://x", "excerpt" => "thirty days"}
      })["claimId"]

    document =
      as.("custody", %{
        "action" => "deposit",
        "area" => "offers",
        "title" => @titles["document"],
        "name" => "prices.md",
        "text" => "Prices."
      })["documentId"]

    as.("entity", %{
      "action" => "types",
      "op" => "declare",
      "area" => "offers",
      "name" => "ledger",
      "kind" => "generic"
    })

    entity =
      as.("entity", %{
        "action" => "create",
        "area" => "offers",
        "type" => "ledger",
        "name" => @titles["entity"]
      })["entityId"]

    pointer =
      as.("pointer", %{
        "action" => "create",
        "area" => "offers",
        "name" => @titles["pointer"],
        "description" => "Where the balance lives.",
        "destination" => entity,
        "procedure" => "Open the sheet and read the total."
      })["pointerId"]

    as.("decide", %{"ids" => [pointer], "action" => "approve"})
    work = as.("work", %{"action" => "create", "area" => "offers", "title" => @titles["work"]})

    gap =
      as.("report_gap", %{"question" => @titles["gap"], "suggestedArea" => "offers"})["gapId"]

    things = %{
      "claim" => claim,
      "document" => document,
      "pointer" => pointer,
      "work" => work["workId"],
      "gap" => gap,
      "entity" => entity
    }

    {started, things}
  end

  defp attach(tool, who, case_id, type, id),
    do: change(tool, who, "case-attach", case_id, type, id)

  defp detach(tool, who, case_id, type, id),
    do: change(tool, who, "case-detach", case_id, type, id)

  defp change(tool, who, action, case_id, type, id) do
    tool.(who, "workflow", %{
      "action" => action,
      "requestId" => unique("a"),
      "id" => case_id,
      "target" => %{"type" => type, "id" => id}
    })
  end

  defp case_get(tool, who, id),
    do: ok(tool.(who, "workflow", %{"action" => "case-get", "id" => id}))

  defp by_type(found), do: Map.new(found["attachments"], &{&1["type"], &1})

  test "WF72 case-get names what hangs only for the types the key may read", %{tool: tool} do
    {%{"caseId" => case_id}, things} = world(tool)
    for {type, id} <- things, do: ok(attach(tool, "marta", case_id, type, id))

    all = by_type(case_get(tool, "pedro", case_id))
    assert Map.new(all, fn {type, a} -> {type, a["title"]} end) == @titles
    assert all["work"]["state"] == "open"
    assert all["gap"]["state"] == "open"
    for type <- ~w(claim document pointer entity), do: refute(all[type]["state"])

    for {denied, _permission} <- @by_type do
      found = case_get(tool, "no-#{denied}", case_id)
      attachments = by_type(found)

      assert attachments[denied]["id"] == things[denied]
      refute Map.has_key?(attachments[denied], "title")
      refute Map.has_key?(attachments[denied], "state")
      refute inspect(found, limit: :infinity, printable_limit: :infinity) =~ @titles[denied]

      for type <- Map.keys(@titles) -- [denied],
          do: assert(attachments[type]["title"] == @titles[type])
    end

    # a key that only reads works: the works are named, the rest keep type and id
    bare = by_type(case_get(tool, "bare", case_id))
    assert bare["work"]["title"] == @titles["work"]

    for type <- Map.keys(@by_type),
        do: assert(Map.keys(bare[type]) -- ~w(type id by at) == [])
  end

  test "WF74 case-detach over MCP takes it off, once, and it may be hung again", %{tool: tool} do
    {%{"caseId" => case_id, "workId" => phase_work}, things} = world(tool)

    assert %{"code" => "invalid_input", "message" => message} =
             refused(attach(tool, "marta", case_id, "work", phase_work))

    assert message =~ "already in the case"

    for {type, id} <- things do
      assert %{"attached" => true} = ok(attach(tool, "pedro", case_id, type, id))
      assert %{"detached" => true} = ok(detach(tool, "pedro", case_id, type, id))

      assert %{"code" => "link_not_found", "message" => not_hung} =
               refused(detach(tool, "pedro", case_id, type, id))

      assert %{"code" => "link_not_found", "message" => missing} =
               refused(detach(tool, "pedro", case_id, type, "#{type}_nope"))

      assert not_hung == "#{type} #{id} not found"
      assert missing == "#{type} #{type}_nope not found"
    end

    assert case_get(tool, "pedro", case_id)["attachments"] == []
    ok(attach(tool, "pedro", case_id, "work", things["work"]))
    found = case_get(tool, "pedro", case_id)

    steps =
      for %{"kind" => kind, "detail" => %{"type" => "work"} = detail} <- found["history"] do
        {kind, detail["id"]}
      end

    work = things["work"]
    assert steps == [{"attached", work}, {"detached", work}, {"attached", work}]
    # the history carries no title over MCP
    refute Enum.any?(found["history"], &get_in(&1, ["detail", "title"]))
  end

  test "WF74 anybody else is forbidden and the key needs the permissions of case-attach",
       %{tool: tool} do
    {%{"caseId" => case_id}, things} = world(tool)
    ok(attach(tool, "marta", case_id, "work", things["work"]))

    assert %{"code" => "forbidden"} =
             refused(detach(tool, "pedro", case_id, "work", things["work"]))

    assert %{"code" => "forbidden"} =
             refused(detach(tool, "reader", case_id, "work", things["work"]))

    assert [_] = case_get(tool, "marta", case_id)["attachments"]

    for type <- ~w(case area) do
      assert %{"code" => "invalid_input"} =
               refused(detach(tool, "marta", case_id, type, things["work"]))
    end
  end
end
