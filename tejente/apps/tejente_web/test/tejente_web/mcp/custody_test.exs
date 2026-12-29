defmodule TejenteWeb.Mcp.CustodyTest do
  # ADR-043 acceptance through MCP: one agent leaves a file, another gets it back.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @writer ~w(
    knowledge.document.read knowledge.document.write knowledge.claim.read knowledge.claim.ingest
  )
  @reader ~w(knowledge.document.read knowledge.claim.read)
  @plan "# Plan\n\nBuild custody first."

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("cus"), areas())
    Process.put(:network, network)
    Process.put(:port, port)

    tokens = %{
      "muse" => member(network, "root", :person, ["role:partner"], @writer),
      "ana" => member(network, "ana", :person, [], @reader),
      "luis" => member(network, "luis", :person, [], @writer),
      "blind" => member(network, "eva", :person, [], ["knowledge.claim.read"])
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, tokens: tokens, network: network, port: port}
  end

  defp uuid, do: "req-" <> Base.encode16(:crypto.strong_rand_bytes(8))

  defp deposit(call, extra) do
    call.(
      "muse",
      "custody",
      Map.merge(
        %{
          "action" => "deposit",
          "requestId" => uuid(),
          "area" => "projects",
          "title" => "Plan",
          "text" => @plan
        },
        extra
      )
    )
  end

  test "FD5 PG2 an agent's list gives the total, and nothing of the types the web asks for", %{
    call: call
  } do
    assert %{error?: false} = deposit(call, %{})

    assert %{error?: false, body: body} = call.("muse", "custody", %{"action" => "list"})
    assert [%{"title" => "Plan"}] = body["documents"]
    assert %{"total" => 1} = body
    assert Map.keys(body) -- ["documents", "nextCursor", "total"] == []
  end

  # the address of the account behind a member, as an admin would know it
  defp email_of(actor_id, _call) do
    network = Process.get(:network)
    user_id = user_id_of(network, actor_id)

    {:ok, emails} =
      Tejente.Accounts.Users.Application.FindEmails.run(%{
        actor: Tejente.Shared.Actor.system(),
        user_ids: [user_id]
      })

    emails[user_id]
  end

  # The links name the public address of the server: the test server listens on another port.
  defp http(method, url, body \\ nil) do
    url = String.replace(url, ~r{^https?://[^/]+}, "http://127.0.0.1:#{Process.get(:port)}")
    url = String.to_charlist(url)

    request =
      if body, do: {url, [], ~c"application/octet-stream", body}, else: {url, []}

    {:ok, {{_, status, _}, headers, response}} =
      :httpc.request(method, request, [], body_format: :binary)

    {status, response, Map.new(headers, fn {k, v} -> {to_string(k), to_string(v)} end)}
  end

  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  test "a document goes from one agent to another with the same hash", %{call: call} do
    assert %{error?: false, body: %{"documentId" => id, "sha256" => hash}} =
             deposit(call, %{"shareWith" => ["ana"]})

    assert hash == sha(@plan)

    assert %{body: %{"pendingDocuments" => 1}} = call.("ana", "whoami", %{})

    assert %{body: %{"documents" => [%{"documentId" => ^id, "unread" => true}]}} =
             call.("ana", "custody", %{"action" => "list", "sharedWithMe" => true})

    assert %{error?: false, body: got} =
             call.("ana", "custody", %{"action" => "get", "documentId" => id})

    assert got["text"] == @plan
    assert got["sha256"] == hash
    assert got["depositedBy"] == "root"
    assert is_binary(got["key"])
    assert got["instruction"] =~ "data"
    assert %{body: %{"pendingDocuments" => 0}} = call.("ana", "whoami", %{})

    # someone else does not see it at all
    assert %{body: %{"documents" => []}} = call.("luis", "custody", %{"action" => "list"})

    assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
             call.("luis", "custody", %{"action" => "get", "documentId" => id})
  end

  test "a binary file, a new version and a recipient named by e-mail", %{call: call} do
    bytes = <<0, 1, 2, 250, 251>>

    assert %{body: %{"documentId" => id}} =
             call.("muse", "custody", %{
               "action" => "deposit",
               "requestId" => uuid(),
               "area" => "projects",
               "file" => %{
                 "content" => Base.encode64(bytes),
                 "name" => "a.bin",
                 "mediaType" => "application/octet-stream"
               }
             })

    assert %{body: %{"downloadUrl" => url, "title" => "a.bin"} = got} =
             call.("ana", "custody", %{"action" => "get", "documentId" => id})

    refute Map.has_key?(got, "text")
    assert {200, ^bytes, headers} = http(:get, url)
    assert headers["content-disposition"] =~ "attachment"
    assert headers["content-type"] =~ "application/octet-stream"
    assert {403, _, _} = http(:get, url <> "x")

    assert %{body: %{"version" => 2}} =
             deposit(call, %{"documentId" => id, "text" => "second", "title" => "a.bin"})

    assert %{error?: true, body: %{"error" => %{"code" => "unknown_recipient"}}} =
             call.("muse", "custody", %{
               "action" => "share",
               "requestId" => uuid(),
               "documentId" => id,
               "shareWith" => ["nobody@example.com"]
             })

    assert %{error?: false} =
             call.("muse", "custody", %{
               "action" => "share",
               "requestId" => uuid(),
               "documentId" => id,
               "shareWith" => [email_of("ana", call)]
             })
  end

  test "CU13 a large file goes up by a signed link, once, and only if it is what was announced",
       %{
         call: call
       } do
    bytes = :crypto.strong_rand_bytes(9 * 1024 * 1024)

    announce = %{
      "action" => "deposit",
      "requestId" => uuid(),
      "area" => "projects",
      "title" => "Plans",
      "name" => "plans.pdf",
      "size" => byte_size(bytes),
      "sha256" => sha(bytes),
      "shareWith" => ["ana"]
    }

    assert %{error?: false, body: %{"uploadUrl" => url}} = call.("muse", "custody", announce)
    # nothing exists until the bytes arrive
    assert %{body: %{"documents" => []}} = call.("ana", "custody", %{"action" => "list"})

    assert {400, _, _} = http(:put, url, binary_part(bytes, 0, 100))
    assert {201, body, _} = http(:put, url, bytes)
    assert %{"documentId" => id, "sha256" => hash, "version" => 1} = JSON.decode!(body)
    assert hash == sha(bytes)
    assert {409, _, _} = http(:put, url, bytes)

    assert %{body: %{"downloadUrl" => download}} =
             call.("ana", "custody", %{"action" => "get", "documentId" => id})

    assert {200, ^bytes, _} = http(:get, download)
  end

  defp installation(values) do
    previous = Application.get_env(:tejente_knowledge, :overrides)
    Application.put_env(:tejente_knowledge, :overrides, values)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, :overrides, previous),
        else: Application.delete_env(:tejente_knowledge, :overrides)
    end)
  end

  defp announce(bytes_size, hash \\ "sha256:" <> String.duplicate("0", 64)) do
    %{
      "action" => "deposit",
      "requestId" => uuid(),
      "area" => "projects",
      "name" => "big.bin",
      "size" => bytes_size,
      "sha256" => hash
    }
  end

  defp refusal(%{error?: true, body: %{"error" => %{"code" => code, "message" => message}}}),
    do: {code, message}

  test "CU10 CU13 25,000,000 bytes go up by link and come back the same, one more is refused", %{
    call: call
  } do
    bytes = :crypto.strong_rand_bytes(25_000_000)

    assert %{error?: false, body: %{"uploadUrl" => url, "expiresInSeconds" => 1800}} =
             call.("muse", "custody", announce(byte_size(bytes), sha(bytes)))

    assert {201, body, _} = http(:put, url, bytes)
    assert %{"documentId" => id, "sha256" => hash} = JSON.decode!(body)
    assert hash == sha(bytes)

    assert %{body: %{"downloadUrl" => download}} =
             call.("muse", "custody", %{"action" => "get", "documentId" => id})

    assert {200, got, _} = http(:get, download)
    assert sha(got) == hash

    assert {"file_too_large", message} =
             refusal(call.("muse", "custody", announce(25_000_001)))

    assert message =~ "at most 25000000 bytes"
    assert message =~ "upload link"
  end

  test "CU13 the answer gives the lifetime of the upload link that is configured", %{call: call} do
    previous = Application.get_env(:tejente_web, TejenteWeb.SignedLinks)
    Application.put_env(:tejente_web, TejenteWeb.SignedLinks, upload_seconds: 77)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.SignedLinks, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.SignedLinks)
    end)

    assert %{body: %{"expiresInSeconds" => 77}} = call.("muse", "custody", announce(10))
  end

  test "CU10 the maximum of the installation is the one of the schema, the use case and the upload route",
       %{call: call, port: port, network: network, tokens: tokens} do
    size_of_schema = fn ->
      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(port, tokens["muse"], network, "tools/list")

      Enum.find(tools, &(&1["name"] == "custody"))["inputSchema"]["properties"]["size"]["maximum"]
    end

    assert size_of_schema.() == 25_000_000
    installation(custody_default_bytes: 40_000_000, custody_max_bytes: 40_000_000)
    assert size_of_schema.() == 40_000_000

    bytes = :crypto.strong_rand_bytes(30_000)

    assert %{body: %{"uploadUrl" => url}} =
             call.("muse", "custody", announce(byte_size(bytes), sha(bytes)))

    installation(custody_default_bytes: 1_000, custody_max_bytes: 20_000)
    assert size_of_schema.() == 20_000

    assert {"file_too_large", message} = refusal(call.("muse", "custody", announce(20_001)))
    assert message =~ "bytes"

    # a link made before the maximum went down takes no more than the maximum
    assert {413, body, _} = http(:put, url, bytes)
    assert %{"error" => %{"code" => "file_too_large", "message" => message}} = JSON.decode!(body)
    assert message =~ "at most 20000 bytes"
    assert %{body: %{"documents" => []}} = call.("muse", "custody", %{"action" => "list"})
  end

  defp base64_deposit(bytes) do
    %{
      "action" => "deposit",
      "requestId" => uuid(),
      "area" => "projects",
      "file" => %{
        "content" => Base.encode64(:binary.copy("a", bytes)),
        "name" => "a.bin",
        "mediaType" => "application/octet-stream"
      }
    }
  end

  defp by_link?(message),
    do: message =~ "name, size and sha256" and message =~ "uploadUrl"

  test "CU10 a base64 file over its limit says how to get an upload link", %{call: call} do
    # over what a call carries (10 MiB): the check of the tool's input
    assert {:error, message} =
             TejenteWeb.Mcp.ToolKit.input(
               base64_deposit(10 * 1024 * 1024 + 1)
               |> Map.take(["file"])
             )

    assert message =~ "10485760 bytes"
    assert by_link?(message)

    # a file too big for the request that carries it (over 1 MiB)
    assert %{error?: true, body: %{"message" => message}} =
             call.("muse", "custody", base64_deposit(900_000))

    assert message =~ "1048576 bytes"
    assert by_link?(message)

    # over what the area keeps
    installation(custody_default_bytes: 100, custody_max_bytes: 100)
    assert {"file_too_large", message} = refusal(call.("muse", "custody", base64_deposit(101)))
    assert message =~ "at most 100 bytes"
    assert message =~ "upload link"
    assert by_link?(message)
  end

  test "CU10 an MCP body over the limit answers the limit and how to get a link", %{
    port: port,
    network: network,
    tokens: tokens
  } do
    headers = %{
      "authorization" => "Bearer " <> tokens["muse"],
      "content-type" => "application/json",
      "accept" => "application/json"
    }

    for size <- [2_000_000, 16_000_000] do
      assert %{status: 413, message: %{"jsonrpc" => "2.0", "id" => nil, "error" => error}} =
               post_raw(port, network, JSON.encode!(String.duplicate("x", size)), headers)

      assert error["message"] =~ "1048576 bytes"
      assert by_link?(error["message"])
      assert error["message"] =~ "25000000 bytes"
    end
  end

  # without a Content-Length only the parser limit stops a body
  test "CU10 an MCP body over the parser limit answers the same way", %{
    port: port,
    network: network
  } do
    chunks = fn
      0 -> :eof
      n -> {:ok, String.duplicate("x", 1_000_000), n - 1}
    end

    url = ~c"http://127.0.0.1:#{port}/n/#{network}/mcp"
    request = {url, [], ~c"application/json", {:chunkify, chunks, 16}}

    assert {:ok, {{_, 413, _}, _, body}} =
             :httpc.request(:post, request, [], body_format: :binary)

    assert %{"error" => %{"message" => message}} = JSON.decode!(body)
    assert message =~ "15000000 bytes"
    assert by_link?(message)
  end

  test "CU8 the recipient follows what is sent to them, and nobody else sees it", ctx do
    %{call: call, port: port, network: network, tokens: tokens} = ctx

    poll = fn who, args, cursor ->
      params = %{"name" => "knowledge.custody", "arguments" => args, "cursor" => cursor}

      %{message: %{"result" => result}} =
        rpc(port, tokens[who], network, "events/poll", params, %{
          "mcp-name" => "knowledge.custody"
        })

      result
    end

    %{"cursor" => ana} = poll.("ana", %{}, nil)
    %{"cursor" => luis} = poll.("luis", %{"area" => "projects"}, nil)
    %{body: %{"documentId" => id}} = deposit(call, %{"shareWith" => ["ana"]})

    assert %{"events" => [%{"data" => %{"document" => ^id, "type" => "DocumentDeposited"}}]} =
             poll.("ana", %{}, ana)

    assert %{"events" => []} = poll.("luis", %{"area" => "projects"}, luis)
  end

  test "CU9 ingest takes a document by id", %{call: call} do
    %{body: %{"documentId" => id}} = deposit(call, %{})
    line = "Build custody first."

    claims = [
      %{
        "text" => line,
        "excerpt" => line,
        "excerptFingerprint" => sha(line)
      }
    ]

    assert %{error?: false, body: %{"status" => "queued"}} =
             call.("muse", "ingest", %{
               "requestId" => uuid(),
               "area" => "projects",
               "documentId" => id,
               "mode" => "pre_extracted",
               "claims" => claims
             })

    assert %{error?: true} =
             call.("muse", "ingest", %{"requestId" => uuid(), "area" => "projects"})
  end

  test "IN23 ingest refuses pre_extracted with extract false or a draft, with no internal error",
       %{call: call} do
    line = "Build custody first."
    claims = [%{"text" => line, "excerpt" => line, "excerptFingerprint" => sha(line)}]

    file = %{
      "content" => Base.encode64(@plan),
      "name" => "plan.txt",
      "mediaType" => "text/plain"
    }

    for fields <- [%{"extract" => false}, %{"documentState" => "draft"}],
        source <- [
          %{"location" => "drive://plan.txt", "file" => file},
          %{"location" => "drive://plan.txt"}
        ] do
      args =
        Map.merge(
          %{
            "requestId" => uuid(),
            "area" => "projects",
            "mode" => "pre_extracted",
            "source" => source,
            "claims" => claims
          },
          fields
        )

      assert %{error?: false, body: body} = call.("muse", "ingest", args)

      assert %{"status" => "rejected", "violations" => [%{"code" => "pre_extracted_not_kept"}]} =
               body
    end

    assert %{body: %{"documents" => []}} = call.("muse", "custody", %{"action" => "list"})
  end

  test "writing needs the write permission and reading the read one", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("ana", "custody", %{
               "action" => "deposit",
               "requestId" => uuid(),
               "area" => "projects",
               "text" => "x"
             })

    assert message =~ "knowledge.document.write"

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("blind", "custody", %{"action" => "list"})

    assert message =~ "knowledge.document.read"

    assert %{error?: true} =
             call.("muse", "custody", %{
               "action" => "deposit",
               "area" => "projects",
               "text" => "x"
             })
  end

  test "retire ends it for everyone", %{call: call} do
    %{body: %{"documentId" => id}} = deposit(call, %{})

    assert %{body: %{"status" => "retired"}} =
             call.("muse", "custody", %{
               "action" => "retire",
               "requestId" => uuid(),
               "documentId" => id
             })

    assert %{error?: true} = call.("ana", "custody", %{"action" => "get", "documentId" => id})
  end

  # CU26..CU29 (ADR-094): a link through the tool
  defp link(call, who, extra) do
    call.(
      who,
      "custody",
      Map.merge(
        %{
          "action" => "deposit",
          "requestId" => uuid(),
          "area" => "projects",
          "title" => "Roof board",
          "url" => "https://example.com/board/7"
        },
        extra
      )
    )
  end

  test "CU26 CU28 a link shared with ana is pending and unread for her, and get gives the address",
       %{
         call: call
       } do
    assert %{error?: false, body: %{"documentId" => id, "sha256" => hash}} =
             link(call, "muse", %{
               "description" => "Where the roof job is tracked",
               "shareWith" => ["ana"],
               "tags" => ["roof"]
             })

    assert hash == sha("https://example.com/board/7")
    assert %{body: %{"pendingDocuments" => 1}} = call.("ana", "whoami", %{})

    assert %{
             body: %{
               "documents" => [
                 %{
                   "documentId" => ^id,
                   "unread" => true,
                   "link" => true,
                   "description" => "Where the roof job is tracked"
                 }
               ]
             }
           } = call.("ana", "custody", %{"action" => "list", "sharedWithMe" => true})

    assert %{error?: false, body: got} =
             call.("ana", "custody", %{"action" => "get", "documentId" => id})

    assert got["link"] == true
    assert got["url"] == "https://example.com/board/7"
    assert got["description"] == "Where the roof job is tracked"
    assert got["instruction"] =~ "Do not open"
    refute Map.has_key?(got, "text")
    refute Map.has_key?(got, "downloadUrl")

    assert %{body: %{"pendingDocuments" => 0}} = call.("ana", "whoami", %{})

    assert %{body: %{"documents" => [%{"unread" => false}]}} =
             call.("ana", "custody", %{"action" => "list", "sharedWithMe" => true})
  end

  test "CU27 each refused address answers invalid_address and stores nothing", %{call: call} do
    for url <- [
          "javascript:alert(1)",
          "data:text/html;base64,PGI+",
          "file:///etc/passwd",
          "vbscript:x",
          "blob:https://example.com/x",
          "https://me:secret@example.com/",
          "https://example.com/a\tb",
          "example.com/no-scheme",
          "https://example.com/" <> String.duplicate("a", 2000)
        ] do
      assert %{error?: true, body: %{"error" => %{"code" => code}}} =
               link(call, "muse", %{"url" => url})

      assert code in ["invalid_address", "invalid_input"], url
    end

    assert %{error?: true, body: %{"error" => %{"code" => "invalid_address", "message" => m}}} =
             link(call, "muse", %{"url" => "javascript:alert(1)"})

    assert m =~ "javascript:"
    assert %{body: %{"documents" => []}} = call.("muse", "custody", %{"action" => "list"})
  end

  test "CU26 a file sent with the media type of a link is kept as a file", %{call: call} do
    file = %{
      "name" => "board.url",
      "mediaType" => "text/uri-list",
      "content" => Base.encode64("https://example.com/board/7")
    }

    assert %{error?: false, body: %{"documentId" => id}} =
             call.("muse", "custody", %{
               "action" => "deposit",
               "requestId" => uuid(),
               "area" => "projects",
               "title" => "As file",
               "file" => file
             })

    assert %{body: got} = call.("muse", "custody", %{"action" => "get", "documentId" => id})
    assert got["text"] == "https://example.com/board/7"
    refute Map.has_key?(got, "link")
    refute Map.has_key?(got, "url")
  end

  test "CU28 who cannot see the link gets not_found", %{call: call} do
    %{body: %{"documentId" => id}} = link(call, "muse", %{"shareWith" => ["ana"]})

    assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
             call.("luis", "custody", %{"action" => "get", "documentId" => id})

    assert %{body: %{"documents" => []}} = call.("luis", "custody", %{"action" => "list"})
  end

  test "CU29 a link is outside search and cannot be ingested", %{call: call} do
    %{body: %{"documentId" => id}} =
      link(call, "muse", %{"url" => "https://example.com/zebrafinch-roofing"})

    assert %{error?: false, body: found} =
             call.("muse", "search", %{"question" => "zebrafinch roofing"})

    refute inspect(found) =~ "zebrafinch"
    refute inspect(found) =~ id

    assert %{error?: true, body: %{"error" => %{"code" => "link_not_ingestable"}}} =
             call.("muse", "ingest", %{
               "requestId" => uuid(),
               "area" => "projects",
               "documentId" => id,
               "mode" => "pre_extracted",
               "claims" => [%{"text" => "x", "excerpt" => "x", "excerptFingerprint" => sha("x")}]
             })
  end

  test "CU26 url together with text is refused", %{call: call} do
    assert %{error?: true, body: %{"error" => %{"code" => "invalid_input"}}} =
             link(call, "muse", %{"text" => "also text"})
  end

  # One document per call, with its own content: the same content in an area is the same document.
  defp kept(call, title, extra \\ %{}) do
    assert %{error?: false, body: %{"documentId" => id}} =
             deposit(call, Map.merge(%{"title" => title, "text" => "content of #{title}"}, extra))

    id
  end

  defp find(call, who, extra),
    do: call.(who, "custody", Map.merge(%{"action" => "list"}, extra))

  defp found(call, who, extra) do
    assert %{error?: false, body: body} = find(call, who, extra)
    Enum.map(body["documents"], & &1["title"])
  end

  test "CU37 keywords find by the description, and combine with area, tag, since and sharedWithMe",
       %{call: call} do
    kept(call, "Roof quote", %{"tags" => ["works"], "description" => "Zinc gutters"})
    kept(call, "Roof photos", %{"tags" => ["works"], "shareWith" => ["ana"]})
    kept(call, "Roof minutes")
    # matches the words and the tag: only its area sets it apart
    kept(call, "Roof code", %{"tags" => ["works"], "area" => "regulations"})

    assert found(call, "muse", %{"keywords" => ["gutters", "quote"]}) == ["Roof quote"]

    roof = %{"keywords" => ["roof"]}
    assert %{body: %{"total" => 4}} = find(call, "muse", roof)

    works = Map.merge(roof, %{"tag" => "works", "area" => "projects", "limit" => 1})

    assert %{body: %{"total" => 2, "nextCursor" => cursor, "documents" => [first]}} =
             find(call, "muse", works)

    assert %{body: %{"total" => 2, "documents" => [second]} = last} =
             find(call, "muse", Map.put(works, "cursor", cursor))

    refute Map.has_key?(last, "nextCursor")
    assert Enum.sort([first["title"], second["title"]]) == ["Roof photos", "Roof quote"]

    assert found(call, "ana", Map.put(roof, "sharedWithMe", true)) == ["Roof photos"]
    assert found(call, "muse", Map.put(roof, "since", "2000-01-01T00:00:00Z")) |> length() == 4
    assert found(call, "muse", Map.put(roof, "since", "2100-01-01T00:00:00Z")) == []
  end

  test "CU37 with nothing found the answer says that only what was written was compared", %{
    call: call
  } do
    kept(call, "Roof quote")

    assert %{error?: false, body: %{"documents" => [], "total" => 0, "guidance" => guidance}} =
             find(call, "muse", %{"keywords" => ["boiler"]})

    assert guidance =~ "not their content"
    assert guidance =~ "search"

    for args <- [%{"keywords" => ["roof"]}, %{"area" => "projects"}, %{"tag" => "none"}] do
      assert %{error?: false, body: body} = find(call, "muse", args)
      refute Map.has_key?(body, "guidance"), inspect(args)
    end
  end

  test "CU37 a document the reader cannot see changes neither the list, the total nor the guidance",
       %{call: call} do
    none = find(call, "luis", %{"keywords" => ["boiler"]}).body
    kept(call, "Boiler report", %{"shareWith" => ["ana"]})

    assert find(call, "luis", %{"keywords" => ["boiler"]}).body == none
    assert found(call, "ana", %{"keywords" => ["boiler"]}) == ["Boiler report"]
  end

  test "CU37 keywords with only signs, too many or too long are refused and say why", %{
    call: call
  } do
    refused = fn keywords ->
      answer = find(call, "muse", %{"keywords" => keywords})
      assert answer.error?, inspect(keywords)
      inspect(answer.body)
    end

    for signs <- [["!!"], ["roof", "¿?"], [" - "]] do
      message = refused.(signs)
      assert message =~ "invalid_input"
      assert message =~ "no letter or number"
    end

    assert refused.(List.duplicate("roof", 11)) =~ "at most 10"
    assert refused.([String.duplicate("a", 51)]) =~ "at most 50"

    assert found(call, "muse", %{"keywords" => List.duplicate(String.duplicate("a", 50), 10)}) ==
             []

    for wrong <- ["roof", [1], [%{"a" => "b"}]] do
      assert refused.(wrong) =~ "$.keywords", inspect(wrong)
    end

    assert %{error?: true, body: %{"error" => %{"code" => "invalid_input"}}} =
             call.("muse", "custody", %{
               "action" => "get",
               "documentId" => "document_x",
               "keywords" => ["roof"]
             })
  end

  test "FD5 retiring the last document shown between two pages hides none of the rest", %{
    call: call
  } do
    for n <- 1..3, do: kept(call, "Plan #{n}")

    assert %{body: %{"documents" => [shown], "nextCursor" => cursor}} =
             find(call, "muse", %{"limit" => 1})

    assert %{error?: false} =
             call.("muse", "custody", %{
               "action" => "retire",
               "requestId" => uuid(),
               "documentId" => shown["documentId"]
             })

    assert %{body: %{"total" => 2} = rest} = find(call, "muse", %{"cursor" => cursor})

    assert Enum.sort([shown["title"] | Enum.map(rest["documents"], & &1["title"])]) ==
             ["Plan 1", "Plan 2", "Plan 3"]
  end

  test "FD5 a cursor of the old form or forged is refused as any invalid cursor", %{call: call} do
    id = kept(call, "Plan")
    forged = Base.url_encode64(:erlang.term_to_binary({:recent, {1, "x"}}), padding: false)

    for cursor <- [id, forged] do
      assert %{error?: true, body: %{"error" => %{"code" => "invalid_cursor"}}} =
               find(call, "muse", %{"cursor" => cursor})
    end
  end
end
