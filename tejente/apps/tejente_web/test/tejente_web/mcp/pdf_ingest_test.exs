defmodule TejenteWeb.Mcp.PdfIngestTest do
  # EV14, IN19, IN20 end to end: a PDF sent through the MCP tools, read by the real `pdftotext` (there is no
  # skip: without Poppler these fail), with the real vault and a model that answers what it is told.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Infrastructure.Scheduler

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    FileReader,
    OpenRouter,
    OpenRouterLlm
  }

  alias TejenteWeb.Composition

  @fixtures Path.expand("../../../../tejente_knowledge/test/fixtures/pdf", __DIR__)
  @roofs "Roofs use a 1.5 mm EPDM membrane."
  @doors "Doors open towards the exit."
  @areas [
    %{
      "id" => "building",
      "owner" => "role:manager",
      "policy" => %{
        "retention" => [%{"fileType" => "pdf", "keep" => "P5Y", "visibility" => "internal"}]
      }
    }
  ]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    dir = Path.join(System.tmp_dir!(), "pdfs-#{System.unique_integer([:positive])}")

    post = fn _url, _headers, _body ->
      claims = for e <- [@roofs, @doors], do: %{text: e, excerpt: e}

      {:ok, 200,
       JSON.encode!(%{
         choices: [%{message: %{content: JSON.encode!(%{claims: claims})}, finish_reason: "stop"}]
       })}
    end

    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: :binary.copy(<<3>>, 32))

    Application.put_env(:tejente_knowledge, OpenRouter,
      llm_model: "a/chat",
      api_key: "k",
      post: post
    )

    Application.put_env(:tejente_web, Composition,
      vault: DiskVault,
      reader: FileReader,
      llm: OpenRouterLlm
    )

    on_exit(fn ->
      File.rm_rf!(dir)
      Application.delete_env(:tejente_knowledge, DiskVault)
      Application.delete_env(:tejente_knowledge, OpenRouter)
      Application.delete_env(:tejente_web, Composition)
    end)

    network = create_network(unique("pdf"), @areas)
    ana = member(network, "ana", :person, ["role:manager"])
    call = fn name, args -> call(port, ana, network, name, args) end
    {:ok, call: call, network: network}
  end

  defp bytes(name), do: File.read!(Path.join(@fixtures, name <> ".pdf"))

  defp pdf(name, media_type \\ "application/pdf"),
    do: %{
      "content" => Base.encode64(bytes(name)),
      "name" => name <> ".pdf",
      "mediaType" => media_type
    }

  defp ingest(call, file, extra \\ %{}) do
    call.(
      "ingest",
      Map.merge(
        %{
          "requestId" => unique("ingest-"),
          "area" => "building",
          "source" => %{"location" => "drive://" <> file["name"], "file" => file}
        },
        extra
      )
    )
  end

  defp run_imports(network) do
    {:ok, config, _} = Composition.load_config(network)
    d = Composition.deps(network, config)
    :ok = d.network_status.record(d.scope, :active)

    Scheduler.tick(:run_imports,
      handle: nil,
      deps: fn id -> Composition.deps(id, config) end,
      network_status: Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus
    )
  end

  # `%{text of the claim => pages of its evidence}` of the proposals to review
  defp pages_cited(call) do
    %{body: %{"proposals" => proposals}} = call.("explore", %{"mode" => "to_review"})

    for p <- proposals, into: %{} do
      %{body: %{"evidence" => evidence}} =
        call.("get_claim", %{"id" => p["id"], "includeEvidence" => true})

      {p["text"], Enum.map(evidence, & &1["document"]["page"])}
    end
  end

  defp documents(call), do: call.("custody", %{"action" => "list"}).body["total"]
  defp imports(call), do: call.("list_imports", %{}).body["imports"]

  test "EV14 a PDF sent in the call gives claims whose evidence says page 1 and page 2", %{
    call: call,
    network: network
  } do
    assert %{body: %{"status" => "queued"}} = ingest(call, pdf("two-pages"))
    run_imports(network)

    assert [%{"status" => "done", "counts" => %{"proposed" => 2}}] = imports(call)
    assert pages_cited(call) == %{@roofs => [1], @doors => [2]}
  end

  test "EV14 the same from a document in custody, which openSource does not give as bytes", %{
    call: call,
    network: network
  } do
    %{body: %{"documentId" => id}} =
      call.("custody", %{
        "action" => "deposit",
        "requestId" => unique("dep-"),
        "area" => "building",
        "file" => pdf("two-pages", "application/octet-stream")
      })

    assert %{body: %{"status" => "queued"}} =
             call.("ingest", %{
               "requestId" => unique("ingest-"),
               "area" => "building",
               "documentId" => id
             })

    run_imports(network)
    assert pages_cited(call) == %{@roofs => [1], @doors => [2]}

    %{body: %{"proposals" => [%{"id" => claim} | _]}} =
      call.("explore", %{"mode" => "to_review"})

    call.("decide", %{"requestId" => unique("ok-"), "ids" => [claim], "action" => "approve"})

    %{body: %{"source" => source}} =
      result = call.("history", %{"id" => claim, "openSource" => true})

    assert %{"copy" => true, "documentId" => ^id, "note" => note} = source
    assert note =~ "downloaded from custody"
    refute Map.has_key?(source, "text")
    refute Map.has_key?(source, "content")
    refute JSON.encode!(result.body) =~ "%PDF"
  end

  for {name, code} <- [
        {"password", "pdf_password"},
        {"damaged", "pdf_damaged"},
        {"not-a-pdf", "file_not_pdf"}
      ] do
    test "IN19 #{name}: refused at the call, with no document and no job", %{call: call} do
      result = ingest(call, pdf(unquote(name)))

      assert %{"error" => %{"code" => unquote(code), "message" => message}} = result.body
      assert message =~ "send"
      assert documents(call) == 0
      assert imports(call) == []
    end
  end

  test "IN19 the help of ingest says the page limit the server has unless it is changed" do
    {:ok, default} = Tejente.Knowledge.Shared.Infrastructure.Settings.ingest_max_pages(%{})

    assert Enum.any?(
             TejenteWeb.Mcp.Definitions.Ingest.help().rules,
             &(&1 =~ "(#{default} unless it was changed)")
           )
  end

  test "IN19 over the page limit: refused at the call, with no document and no job", %{call: call} do
    previous = Application.get_env(:tejente_knowledge, :overrides)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, :overrides, previous),
        else: Application.delete_env(:tejente_knowledge, :overrides)
    end)

    Application.put_env(
      :tejente_knowledge,
      :overrides,
      Keyword.put(Enum.to_list(previous || []), :ingest_max_pages, 3)
    )

    assert %{"error" => %{"code" => "pdf_too_many_pages", "message" => message}} =
             ingest(call, pdf("four-pages")).body

    assert message =~ "4 pages" and message =~ "at most 3" and message =~ "split"
    assert documents(call) == 0
    assert imports(call) == []
  end

  test "IN19 a document in custody that asks for a password makes no job", %{call: call} do
    %{body: %{"documentId" => id}} =
      call.("custody", %{
        "action" => "deposit",
        "requestId" => unique("dep-"),
        "area" => "building",
        "file" => pdf("password")
      })

    assert %{"error" => %{"code" => "pdf_password"}} =
             call.("ingest", %{
               "requestId" => unique("ingest-"),
               "area" => "building",
               "documentId" => id
             }).body

    assert imports(call) == []
  end

  test "IN19 a PDF kept without extracting it is not checked", %{call: call} do
    assert %{body: %{"status" => "custodied"}} =
             ingest(call, pdf("password"), %{"extract" => false})
  end

  test "IN20 a scan fails in the job and list_imports says why; a blank page is named", %{
    call: call,
    network: network
  } do
    ingest(call, pdf("scan"))
    ingest(call, pdf("blank-page"))
    run_imports(network)

    by_location = Map.new(imports(call), &{&1["location"], &1})

    assert %{"status" => "failed", "error" => error, "counts" => counts} =
             by_location["drive://scan.pdf"]

    assert error =~ "probably a scan"
    assert counts["failure"] == %{"code" => "pdf_no_text"}

    assert %{"status" => "done", "counts" => %{"pagesWithoutText" => [2]}} =
             by_location["drive://blank-page.pdf"]

    assert documents(call) == 2
  end
end
