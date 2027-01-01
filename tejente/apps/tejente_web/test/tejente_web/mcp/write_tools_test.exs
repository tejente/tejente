defmodule TejenteWeb.Mcp.WriteToolsTest do
  # The write tools as an MCP client uses them, over HTTP (MC4).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.Composition
  alias TejenteWeb.Test.RaisingEmbedder

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @areas [
    %{
      "id" => "building",
      "owner" => "role:manager",
      "policy" => %{"forbiddenData" => ["email", "national_id", "/PO-\\d{4}/"]}
    },
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("w"), @areas)

    tokens = %{
      "ana" => member(network, "ana", :person, ["role:manager"]),
      "pedro" => member(network, "pedro"),
      "agent" => member(network, "agent:ana", :agent, ["role:manager"]),
      "reader" => member(network, "reader", :person, [], ["knowledge.claim.read"]),
      "writer" =>
        member(network, "writer", :person, [], [
          "knowledge.claim.read",
          "knowledge.claim.propose"
        ])
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, network: network}
  end

  defp rid, do: "request-#{System.unique_integer([:positive])}"

  defp proposal(text \\ @wool, extra \\ %{}) do
    Map.merge(
      %{
        "requestId" => rid(),
        "type" => "new",
        "area" => "building",
        "text" => text,
        "source" => %{"location" => "drive://a", "excerpt" => text}
      },
      extra
    )
  end

  test "AC1 what an agent key does is written with the key's name and id, and not as a person's",
       %{
         call: call,
         network: network
       } do
    assert %{error?: false} = call.("pedro", "propose", proposal())

    {:ok, config, _} = Composition.load_config(network)
    d = Composition.deps(network, config)
    [created] = d.events.read(d.scope, %{types: ["ProposalCreated"]}) |> Enum.to_list()

    assert is_binary(created.data.via) and is_binary(created.data.via_id)
    refute Map.has_key?(created.data, :human)
  end

  test "MC4 propose, review, approve and find", %{call: call} do
    queued = call.("pedro", "propose", proposal()).body
    assert %{"status" => "queued", "queuedFor" => "role:manager"} = queued

    review = call.("ana", "explore", %{"mode" => "to_review"}).body

    assert %{
             "totals" => %{"proposals" => 1},
             "proposals" => [%{"id" => id, "text" => @wool, "author" => "pedro"}]
           } = review

    assert id == queued["claimId"]

    decided =
      call.("ana", "decide", %{"requestId" => rid(), "ids" => [id], "action" => "approve"}).body

    assert %{"results" => [%{"ok" => true}]} = decided

    assert %{"results" => [%{"id" => ^id} | _]} =
             call.("pedro", "search", %{"question" => @wool}).body
  end

  test "DQ4 a batch with a change is refused with the ids to approve one by one", %{call: call} do
    first = call.("pedro", "propose", proposal()).body["claimId"]

    call.("ana", "decide", %{"requestId" => rid(), "ids" => [first], "action" => "approve"})

    change =
      call.(
        "pedro",
        "propose",
        proposal("Ventilated facade insulation uses 12 cm mineral wool in zone B.", %{
          "type" => "change",
          "about" => first
        })
      ).body["claimId"]

    new =
      call.("pedro", "propose", proposal("Anchors are stainless steel A4 in coastal works.")).body[
        "claimId"
      ]

    refused =
      call.("ana", "decide", %{
        "requestId" => rid(),
        "ids" => [new, change],
        "action" => "approve"
      })

    assert refused.error?
    assert inspect(refused.body) =~ change

    one = %{"requestId" => rid(), "ids" => [change], "action" => "approve"}
    assert %{"results" => [%{"ok" => true}]} = call.("ana", "decide", one).body
  end

  test "MC4 only the owner decides: not an employee, nor an agent holding the owner role", %{
    call: call
  } do
    %{"claimId" => id} = call.("pedro", "propose", proposal()).body

    for who <- ["pedro", "agent"] do
      body =
        call.(who, "decide", %{"requestId" => rid(), "ids" => [id], "action" => "approve"}).body

      assert %{"results" => [%{"ok" => false, "error" => %{"code" => "forbidden"}}]} = body
    end

    assert %{"totals" => %{"proposals" => 0}} =
             call.("agent", "explore", %{"mode" => "to_review"}).body
  end

  test "RQ2 pages the review queue with list and nextCursor", %{call: call} do
    for i <- 1..3 do
      queued = call.("pedro", "propose", proposal("Zone B uses #{i} cm of wool.")).body
      assert %{"status" => "queued"} = queued
    end

    first = call.("ana", "explore", %{"mode" => "to_review", "limit" => 2}).body
    assert %{"totals" => %{"proposals" => 3}, "nextCursor" => %{"proposals" => cursor}} = first
    assert length(first["proposals"]) == 2

    rest =
      call.("ana", "explore", %{
        "mode" => "to_review",
        "limit" => 2,
        "list" => "proposals",
        "cursor" => cursor
      }).body

    assert length(rest["proposals"]) == 1
    refute Map.has_key?(rest, "nextCursor")

    ids = Enum.map(first["proposals"] ++ rest["proposals"], & &1["id"])
    assert ids == Enum.uniq(ids)
  end

  test "MV3 move_claim queues a move for the owner of a reviewed area and decide applies it", %{
    call: call
  } do
    id =
      call.("pedro", "propose", proposal("Zone B limit is 0.41.", %{"area" => "projects"})).body[
        "claimId"
      ]

    assert %{
             "status" => "queued",
             "claimId" => ^id,
             "proposalId" => proposal_id,
             "queuedFor" => "role:manager"
           } =
             call.("pedro", "move_claim", %{
               "requestId" => rid(),
               "id" => id,
               "area" => "building",
               "reason" => "Technical content belongs with the building solutions."
             }).body

    review = call.("ana", "explore", %{"mode" => "to_review"}).body

    assert [%{"id" => ^proposal_id, "kind" => "move", "movesFrom" => "projects"}] =
             review["proposals"]

    assert %{"results" => [%{"ok" => true}]} =
             call.("ana", "decide", %{
               "requestId" => rid(),
               "ids" => [proposal_id],
               "action" => "approve"
             }).body

    assert %{"area" => "building", "version" => 2, "state" => "active"} =
             call.("ana", "get_claim", %{"id" => id}).body

    # an area nobody sees is not found, whoever asks
    assert %{error?: true, body: %{"error" => %{"code" => "area_not_found"}}} =
             call.("ana", "move_claim", %{
               "requestId" => rid(),
               "id" => id,
               "area" => "nowhere",
               "reason" => "x"
             })
  end

  test "MC4 links, disputes, reports gaps and subscribes", %{call: call} do
    publish = fn text ->
      call.("pedro", "propose", proposal(text, %{"area" => "projects"})).body["claimId"]
    end

    norm = publish.("Zone B limit is 0.41.")
    wool = publish.(@wool)

    assert %{"created" => true} =
             call.("pedro", "link", %{
               "requestId" => rid(),
               "from" => wool,
               "to" => norm,
               "type" => "depends_on"
             }).body

    assert %{"error" => %{"code" => "cycle"}} =
             call.("pedro", "link", %{
               "requestId" => rid(),
               "from" => norm,
               "to" => wool,
               "type" => "depends_on"
             }).body

    assert %{"isNew" => true} =
             call.("pedro", "dispute", %{
               "requestId" => rid(),
               "id" => wool,
               "type" => "doubtful",
               "reason" => "6 cm"
             }).body

    assert %{"isNew" => true} =
             call.("pedro", "report_gap", %{"requestId" => rid(), "question" => "Which supplier?"}).body

    sub =
      call.("pedro", "subscribe", %{
        "requestId" => rid(),
        "target" => %{"claim" => wool},
        "until" => DateTime.utc_now() |> DateTime.add(30, :day) |> DateTime.to_iso8601()
      }).body

    assert %{"subscriptionId" => sub_id} = sub
    names = Enum.map(sub["events"], & &1["name"])
    assert names == ~w(knowledge.change knowledge.expiry knowledge.dispute knowledge.suspicion)
    assert Enum.all?(sub["events"], &(&1["arguments"] == %{"claim" => wool}))

    assert %{"cancelled" => ^sub_id} =
             call.("pedro", "subscribe", %{"requestId" => rid(), "cancel" => sub_id}).body
  end

  test "MC4 a repeated requestId returns the same result, only to the same actor", %{call: call} do
    cmd = proposal()
    first = call.("pedro", "propose", cmd).body
    assert call.("pedro", "propose", cmd).body == first
    assert call.("ana", "propose", cmd).body["claimId"] != first["claimId"]
  end

  test "MC4 the same request sent several times at once has effects once", %{call: call} do
    cmd = proposal()

    answers =
      1..3
      |> Enum.map(fn _ -> Task.async(fn -> call.("pedro", "propose", cmd) end) end)
      |> Task.await_many()

    assert Enum.map(answers, & &1.error?) == [false, false, false]
    assert answers |> Enum.map(& &1.body["claimId"]) |> Enum.uniq() |> length() == 1
  end

  test "MC4 requires a requestId and accepts no actor, state or unknown field", %{call: call} do
    without = Map.delete(proposal(), "requestId")

    for args <- [
          without,
          proposal(@wool, %{"author" => "ana"}),
          proposal(@wool, %{"state" => "active"})
        ] do
      assert call.("pedro", "propose", args).error?
    end
  end

  test "MC4 rejects forbidden data", %{call: call} do
    for text <- ["Ask juan@estudio.es.", "DNI 12345678Z signs.", "Order PO-2044 applies."] do
      %{body: body} = call.("pedro", "propose", proposal(text))
      assert body["status"] == "rejected"
      # once for the text and once for the excerpt, which here are the same
      assert Enum.map(body["violations"], & &1["code"]) == ["forbidden_data", "forbidden_data"]
    end
  end

  test "MC4 hides the details of internal errors, also inside decide", %{call: call} do
    %{"claimId" => id} = call.("pedro", "propose", proposal()).body

    previous = Application.get_env(:tejente_web, Composition, [])
    Application.put_env(:tejente_web, Composition, embedder: RaisingEmbedder)
    on_exit(fn -> Application.put_env(:tejente_web, Composition, previous) end)

    decided =
      call.("ana", "decide", %{"requestId" => rid(), "ids" => [id], "action" => "approve"})

    searched = call.("pedro", "search", %{"question" => "x"})

    assert %{"results" => [%{"error" => %{"code" => "internal_error"}}]} = decided.body
    assert %{"error" => %{"code" => "internal_error"}} = searched.body
    refute JSON.encode!([decided.body, searched.body]) =~ "10.0.0.5"
  end

  test "AU2 a read-only key cannot propose", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             call.("reader", "propose", proposal())
  end

  test "AU2 a key without decide cannot decide", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             call.("writer", "decide", %{
               "requestId" => rid(),
               "ids" => ["claim_none"],
               "action" => "approve"
             })
  end
end
