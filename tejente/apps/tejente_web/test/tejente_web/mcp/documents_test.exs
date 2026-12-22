defmodule TejenteWeb.Mcp.DocumentsTest do
  # Documents through the MCP tools, with the real vault and reader (MC5).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Infrastructure.Scheduler

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    NoLlm,
    OpenRouter,
    OpenRouterLlm,
    TextReader
  }

  alias TejenteWeb.Composition

  @line "Roofs use a 1.5 mm EPDM membrane."
  @text "# Roofs\n#{@line}\n"
  @document %{
    "content" => Base.encode64(@text),
    "name" => "roofs.md",
    "mediaType" => "text/markdown"
  }
  @areas [
    %{
      "id" => "building",
      "owner" => "role:manager",
      "policy" => %{
        "retention" => [%{"fileType" => "md", "keep" => "P5Y", "visibility" => "internal"}]
      }
    }
  ]

  # Pages without a PDF: a form feed ends a page here.
  defmodule PagedReader do
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

    @impl true
    def types, do: [{"text/plain", ".txt"}, {"text/markdown", ".md"}]

    @impl true
    def check(_content, _media_type), do: :ok

    @impl true
    def read(content, _media_type) do
      pages = String.split(content, "\f")
      {:ok, for({text, n} <- Enum.with_index(pages, 1), do: %{page: n, text: text})}
    end
  end

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    dir = Path.join(System.tmp_dir!(), "docs-#{System.unique_integer([:positive])}")
    {:ok, script} = Agent.start_link(fn -> %{claims: []} end)

    post = fn _url, _headers, _body ->
      content = script |> Agent.get(& &1) |> JSON.encode!()

      {:ok, 200,
       JSON.encode!(%{choices: [%{message: %{content: content}, finish_reason: "stop"}]})}
    end

    previous =
      for key <- [Composition, DiskVault, OpenRouter],
          into: %{},
          do:
            {key,
             Application.get_env(:tejente_web, key) ||
               Application.get_env(:tejente_knowledge, key)}

    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: :binary.copy(<<3>>, 32))

    Application.put_env(:tejente_knowledge, OpenRouter,
      llm_model: "a/chat",
      api_key: "k",
      post: post
    )

    Application.put_env(:tejente_web, Composition,
      vault: DiskVault,
      reader: TextReader,
      llm: OpenRouterLlm
    )

    on_exit(fn ->
      File.rm_rf!(dir)
      Application.delete_env(:tejente_knowledge, DiskVault)
      Application.delete_env(:tejente_knowledge, OpenRouter)
      Application.delete_env(:tejente_web, Composition)
      _ = previous
    end)

    network = create_network(unique("d"), @areas)
    ana = member(network, "ana", :person, ["role:manager"])
    call = fn name, args -> call(port, ana, network, name, args) end
    {:ok, call: call, script: script, network: network}
  end

  defp run_imports(network) do
    {:ok, config, _} = Composition.load_config(network)

    # the projection of the networks context learns of the network from its outbox, not drained here
    d = Composition.deps(network, config)
    :ok = d.network_status.record(d.scope, :active)

    Scheduler.tick(:run_imports,
      handle: nil,
      deps: fn id -> Composition.deps(id, config) end,
      network_status: Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus
    )
  end

  test "MC5 ingest, review, approve and open the stored source", %{
    call: call,
    script: script,
    network: network
  } do
    Agent.update(script, fn _ -> %{claims: [%{text: @line, excerpt: @line}]} end)

    queued =
      call.("ingest", %{
        "requestId" => "ingest-001",
        "area" => "building",
        "source" => %{"location" => "drive://roofs.md", "file" => @document}
      })

    assert queued.body["status"] == "queued"
    run_imports(network)

    %{body: %{"proposals" => [candidate | _]}} = call.("explore", %{"mode" => "to_review"})
    assert %{"text" => @line, "location" => "drive://roofs.md"} = candidate

    call.("decide", %{
      "requestId" => "approve-001",
      "ids" => [candidate["id"]],
      "action" => "approve"
    })

    history = call.("history", %{"id" => candidate["id"], "openSource" => true}).body

    assert %{"copy" => true, "text" => @text, "location" => "drive://roofs.md"} =
             history["source"]
  end

  test "AI9 list_imports shows what each import cost, split into extraction and embeddings", %{
    call: call,
    script: script,
    network: network
  } do
    Agent.update(script, fn _ -> %{claims: [%{text: @line, excerpt: @line}]} end)

    %{body: %{"jobId" => job}} =
      call.("ingest", %{
        "requestId" => "ingest-cost-001",
        "area" => "building",
        "source" => %{"location" => "drive://roofs.md", "file" => @document}
      })

    scope = Tejente.Knowledge.Shared.Domain.Scope.new(network)

    entry = fn kind, cost ->
      %{
        at: ~U[2026-12-15 10:00:00Z],
        kind: kind,
        operation: "test",
        model: "a/model",
        cost: Decimal.new(cost),
        cost_source: "provider",
        status: "ok",
        job_id: job,
        document_id: "document_1",
        area: "building"
      }
    end

    :ok =
      Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog.record(scope, entry.("chat", "0.25"))

    :ok =
      Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog.record(
        scope,
        entry.("embedding", "0.01")
      )

    assert %{body: %{"imports" => [%{"id" => ^job, "cost" => cost}]}} =
             call.("list_imports", %{})

    assert cost == %{"usd" => 0.26, "extraction" => 0.25, "embeddings" => 0.01, "calls" => 2}
  end

  test "EV7 get_claim with includeEvidence gives the text the claim was taken from", %{
    call: call,
    script: script,
    network: network
  } do
    Agent.update(script, fn _ -> %{claims: [%{text: @line, excerpt: @line}]} end)

    %{body: %{"jobId" => job}} =
      call.("ingest", %{
        "requestId" => "ingest-evidence-001",
        "area" => "building",
        "source" => %{"location" => "drive://roofs.md", "file" => @document}
      })

    run_imports(network)
    %{body: %{"proposals" => [candidate | _]}} = call.("explore", %{"mode" => "to_review"})

    assert %{body: plain} = call.("get_claim", %{"id" => candidate["id"]})
    refute Map.has_key?(plain, "evidence")

    assert %{body: %{"evidence" => [evidence]}} =
             call.("get_claim", %{"id" => candidate["id"], "includeEvidence" => true})

    assert %{"kind" => "evidence", "status" => "unapproved", "text" => text} = evidence
    assert text =~ @line
    assert %{"version" => 1, "position" => 0, "sha256" => _, "id" => _} = evidence["document"]
    refute Map.has_key?(evidence["document"], "page")
    assert is_binary(job)
  end

  test "EV6 search adds the text of the document as evidence when no claim answers", %{
    call: call,
    script: script,
    network: network
  } do
    Agent.update(script, fn _ -> %{claims: [%{text: @line, excerpt: @line}]} end)

    call.("ingest", %{
      "requestId" => "ingest-search-001",
      "area" => "building",
      "source" => %{"location" => "drive://roofs.md", "file" => @document}
    })

    run_imports(network)

    # the claim is still in review, so nothing active answers: the document's own text does
    assert %{body: body} = call.("search", %{"question" => @line})
    assert body["results"] == []

    assert [%{"kind" => "evidence", "status" => "unapproved", "text" => text} = evidence | _] =
             body["evidence"]

    assert text =~ @line
    assert %{"version" => 1, "position" => 0} = evidence["document"]
    assert body["guidance"] =~ "never as what the company affirms"
  end

  # Acceptance of request 13, run in a network this test creates (never a real one): the original
  # goes to custody, the claim summarises it, the evidence keeps what the summary dropped, and it
  # follows the claim and the document.
  test "EV-ACCEPT the evidence layer: detail below the claim, text with no claim, and what follows",
       %{call: call, script: script, network: network} do
    claim = "Roofs use a 1.5 mm EPDM membrane."
    detail = "The penalty for late delivery is 0.7 % per week, capped at 5 %."
    delivery = "Subcontractors deliver the facade panels in March."
    text = "# Roofs\n#{claim} #{detail}\n\n# Delivery\n#{delivery}\n"

    Agent.update(script, fn _ -> %{claims: [%{text: claim, excerpt: claim}]} end)

    # 1. a document with a detail the extraction summarises, ingested: the claim exists and its
    #    evidence keeps document, version, hash and position
    %{body: %{"status" => "queued"}} =
      call.("ingest", %{
        "requestId" => "accept-001",
        "area" => "building",
        "source" => %{
          "location" => "drive://contract.md",
          "file" => %{
            "content" => Base.encode64(text),
            "name" => "contract.md",
            "mediaType" => "text/markdown"
          }
        }
      })

    run_imports(network)
    %{body: %{"proposals" => [candidate | _]}} = call.("explore", %{"mode" => "to_review"})
    assert candidate["text"] == claim

    %{body: %{"results" => [%{"ok" => true}]}} =
      call.("decide", %{
        "requestId" => "accept-002",
        "ids" => [candidate["id"]],
        "action" => "approve"
      })

    %{body: %{"evidence" => [evidence]}} =
      call.("get_claim", %{"id" => candidate["id"], "includeEvidence" => true})

    assert evidence["text"] =~ detail
    document = evidence["document"]
    assert %{"version" => 1, "position" => 0} = document

    %{body: custody} = call.("custody", %{"action" => "get", "documentId" => document["id"]})
    assert custody["sha256"] == document["sha256"]

    # 2. searching the claim answers from the claim, with no evidence floor; the detail is one
    #    step down, labelled as evidence
    %{body: answered} = call.("search", %{"question" => claim})
    assert answered["outcome"] == "answered"
    assert [%{"id" => id}] = Enum.take(answered["results"], 1)
    assert id == candidate["id"]
    refute Map.has_key?(answered, "evidence")

    # 3. text in the document that no claim covers: unapproved evidence and a predicted gap
    %{body: uncovered} = call.("search", %{"question" => delivery})
    # the network says it does not know (the closest claim is not an answer); the text is evidence
    assert uncovered["answered"] == false
    assert uncovered["outcome"] in ["none", "weak"]

    assert [%{"kind" => "evidence", "status" => "unapproved", "text" => ^delivery} | _] =
             uncovered["evidence"]

    %{body: review} = call.("explore", %{"mode" => "to_review"})
    assert Enum.any?(review["predicted"], &(&1["question"] == delivery))

    # 4. disputing the claim: its evidence stops answering
    call.("dispute", %{
      "requestId" => "accept-003",
      "id" => candidate["id"],
      "type" => "doubtful",
      "reason" => "6 cm on site."
    })

    %{body: doubted} = call.("search", %{"question" => claim})
    refute Enum.any?(Map.get(doubted, "evidence", []), &(&1["text"] =~ detail))

    #    retiring the document: the rest of its text leaves the search too
    assert %{body: %{"status" => "retired"}} =
             call.("custody", %{
               "action" => "retire",
               "requestId" => "accept-004",
               "documentId" => document["id"]
             })

    %{body: gone} = call.("search", %{"question" => delivery})
    refute Map.has_key?(gone, "evidence")
  end

  test "MC5 keeps a proposal's attachment as evidence", %{call: call} do
    %{body: body} =
      call.("propose", %{
        "requestId" => "propose-001",
        "type" => "new",
        "area" => "building",
        "text" => @line,
        "source" => %{"location" => "drive://roofs.md", "file" => @document}
      })

    history = call.("history", %{"id" => body["claimId"], "openSource" => true}).body
    assert %{"copy" => true, "text" => @text} = history["source"]
  end

  test "MC5 without a model, only keeps files and takes pre-extracted claims", %{call: call} do
    Application.put_env(:tejente_web, Composition,
      vault: DiskVault,
      reader: TextReader,
      llm: NoLlm
    )

    ingest = fn id, extra ->
      call.(
        "ingest",
        Map.merge(
          %{
            "requestId" => id,
            "area" => "building",
            "source" => %{"location" => "drive://roofs.md", "file" => @document}
          },
          extra
        )
      )
    end

    assert %{"error" => %{"code" => "llm_unavailable"}} = ingest.("request-1", %{}).body
    assert %{"status" => "custodied"} = ingest.("request-2", %{"extract" => false}).body

    assert %{"items" => [], "degraded" => false} =
             call.("explore", %{"mode" => "answerable"}).body
  end

  test "MC5 never fetches: a file is required", %{call: call} do
    result =
      call.("ingest", %{
        "requestId" => "request-3",
        "area" => "building",
        "source" => %{"location" => "http://169.254.169.254/"}
      })

    assert %{"error" => %{"code" => "file_required"}} = result.body
  end

  test "MC5 serves every explore mode", %{call: call, script: script} do
    Agent.update(script, fn _ -> %{questions: []} end)
    call.("search", %{"question" => "Who signs the certificate?"})
    call.("search", %{"question" => "Who signs the certificate?"})

    assert %{"items" => [%{"question" => "Who signs the certificate?"} | _]} =
             call.("explore", %{"mode" => "likely_gaps"}).body

    assert %{"items" => [_ | _]} = call.("explore", %{"mode" => "popular"}).body
    refute call.("explore", %{"mode" => "for_me", "context" => "site manager"}).error?
  end

  test "EV13 get_claim and search give the page of the evidence, and omit it without pages", %{
    call: call,
    script: script,
    network: network
  } do
    Application.put_env(:tejente_web, Composition,
      vault: DiskVault,
      reader: PagedReader,
      llm: OpenRouterLlm
    )

    Agent.update(script, fn _ -> %{claims: [%{text: @line, excerpt: @line}]} end)
    paged = %{@document | "content" => Base.encode64("Cover.\f#{@line}")}

    call.("ingest", %{
      "requestId" => "ingest-pages-001",
      "area" => "building",
      "source" => %{"location" => "drive://roofs.md", "file" => paged}
    })

    run_imports(network)
    %{body: %{"proposals" => [candidate | _]}} = call.("explore", %{"mode" => "to_review"})

    assert %{body: %{"evidence" => [evidence]}} =
             call.("get_claim", %{"id" => candidate["id"], "includeEvidence" => true})

    assert %{"page" => 2, "position" => 1} = evidence["document"]

    assert %{body: %{"evidence" => found}} = call.("search", %{"question" => @line})
    assert Enum.find(found, &(&1["text"] == @line))["document"]["page"] == 2
  end
end
