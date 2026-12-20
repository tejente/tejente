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
end
