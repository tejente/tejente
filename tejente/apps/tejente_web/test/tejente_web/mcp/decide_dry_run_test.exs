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
    knowledge.entity.read
    knowledge.entity.write
    knowledge.pointer.read
    knowledge.pointer.write
    knowledge.skill.read
    knowledge.skill.write
    knowledge.access.read
    knowledge.access.write
    networks.area.manage
    networks.role.read
  )

  # an area only the partners read, shown to the rest as a door to ask for
  @margins %{
    "id" => "margins",
    "owner" => "role:partner",
    "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
  }

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @anchors "The wool is fixed with stainless steel anchors."

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("dry"), areas() ++ [@margins])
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

  defp done(call, name, args) do
    assert %{error?: false, body: body} =
             call.(name, Map.put_new(args, "requestId", unique("req")))

    body
  end

  defp approve(call, id), do: done(call, "decide", %{"ids" => [id], "action" => "approve"})

  # one pending object of each type that cannot be simulated, by the prefix of its id
  defp pending_objects(call, as_other) do
    skill =
      done(call, "skill", %{
        "action" => "publish",
        "area" => "projects",
        "name" => "close-offers",
        "version" => "1.0.0",
        "text" => "---\nname: close-offers\ndescription: Offers\n---\nSteps.",
        "confirm" => true
      })

    done(call, "entity", %{
      "action" => "types",
      "op" => "declare",
      "area" => "projects",
      "name" => "ledger",
      "kind" => "generic"
    })

    entity =
      done(call, "entity", %{
        "action" => "create",
        "area" => "projects",
        "type" => "ledger",
        "name" => "Offers ledger",
        "externalId" => "offers-1"
      })

    pointer = fn name ->
      done(call, "pointer", %{
        "action" => "create",
        "area" => "projects",
        "name" => name,
        "description" => "Where #{name} lives.",
        "destination" => entity["entityId"],
        "procedure" => "Open the sheet and read the total."
      })["pointerId"]
    end

    revised = pointer.("The balance")
    approve(call, revised)

    revision =
      done(call, "pointer", %{"action" => "revise", "id" => revised, "procedure" => "New."})

    workflow =
      done(call, "workflow", %{
        "action" => "create",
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

    assert %{error?: false} =
             call.("manage_areas", %{
               "action" => "update",
               "areaId" => "margins",
               "visibility" => "discoverable"
             })

    request =
      done(as_other, "access", %{
        "action" => "request",
        "area" => "margins",
        "reason" => "To prepare the offer."
      })

    %{
      "skillv" => skill["versionId"],
      "pointer" => pointer.("The margin"),
      "ptrr" => revision["revisionId"],
      "wfv" => workflow["versionId"],
      "areq" => request["id"]
    }
  end

  test "DE14 a type that cannot be simulated gets the same answer whether it exists or not", %{
    call: call,
    as_other: as_other
  } do
    objects = pending_objects(call, as_other)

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

    expected = answer.("wfv_" <> Ecto.UUID.generate())
    assert {"invalid_input", _} = expected

    for {prefix, id} <- objects do
      assert String.starts_with?(id, prefix <> "_")
      assert answer.(id) == expected
      assert answer.(prefix <> "_" <> Ecto.UUID.generate()) == expected
    end

    # nothing was decided: each one is still there to approve
    for {_prefix, id} <- objects,
        do: assert(%{"results" => [%{"ok" => true}]} = approve(call, id))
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

  test "ME3 merging into a claim the decider cannot see answers as into one that does not exist",
       %{
         port: port
       } do
    # pedro may merge here, and reads nothing of `margins`
    floor = %{
      "id" => "floor",
      "owner" => "role:partner",
      "policy" => %{
        "level" => "open",
        "defaultVisibility" => "internal",
        "delegations" => [%{"to" => "pedro", "actions" => ["merge"]}]
      }
    }

    network = create_network(unique("hidden"), areas() ++ [@margins, floor])
    marta = member(network, "marta", :person, ["role:partner"], @permissions)
    pedro = member(network, "pedro", :person, [], @permissions)

    [mine, hidden] =
      for {area, text} <- [{"floor", @wool}, {"margins", @anchors}] do
        args = %{
          "requestId" => unique("req"),
          "type" => "new",
          "area" => area,
          "text" => text,
          "source" => %{"location" => "drive://x", "excerpt" => text}
        }

        assert %{body: %{"claimId" => id}} = call(port, marta, network, "propose", args)
        id
      end

    absent = "claim_" <> Ecto.UUID.generate()

    for dry_run <- [true, false] do
      [on_hidden, on_absent] =
        for into <- [hidden, absent] do
          args = %{
            "requestId" => unique("req"),
            "ids" => [mine],
            "action" => "merge",
            "mergeInto" => into,
            "dryRun" => dry_run
          }

          call(port, pedro, network, "decide", args)
        end

      assert %{error?: false, body: %{"results" => [%{"error" => %{"code" => "not_found"}}]}} =
               on_absent

      as_sent = on_hidden |> inspect() |> String.replace(hidden, absent)
      assert as_sent == inspect(on_absent), inspect({on_hidden, on_absent})
    end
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
