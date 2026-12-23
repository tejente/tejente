defmodule TejenteWeb.Mcp.VaultFailuresTest do
  # CU33 and CU35 at the edges: what MCP and the custody links answer when S3 does not.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, S3Vault}
  alias Tejente.Knowledge.Test.S3Server
  alias TejenteWeb.Test.VaultStart

  @moduletag :s3
  @all TejenteWeb.Test.McpHelpers.member_permissions()
  @chunk 4_000

  setup_all do
    real_connections()
    prefix = "down-" <> Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)

    release =
      prefix
      |> S3Server.environment()
      |> Map.put("TEJENTE_VAULT_DIR", "")
      |> VaultStart.read()

    s3 = release[:tejente_knowledge][S3Vault]
    S3Server.ready!(s3[:s3])

    before =
      for {app, key} <- [
            {:tejente_knowledge, DiskVault},
            {:tejente_knowledge, S3Vault},
            {:tejente_knowledge, :overrides},
            {:tejente_web, TejenteWeb.Composition}
          ],
          do: {app, key, Application.get_env(app, key)}

    Application.put_env(:tejente_knowledge, DiskVault, release[:tejente_knowledge][DiskVault])
    Application.put_env(:tejente_knowledge, S3Vault, s3)

    Application.put_env(:tejente_knowledge, :overrides,
      custody_default_bytes: 100_000,
      custody_max_bytes: 100_000,
      custody_chunk_bytes: @chunk
    )

    Application.put_env(
      :tejente_web,
      TejenteWeb.Composition,
      Keyword.put(
        Application.get_env(:tejente_web, TejenteWeb.Composition, []),
        :vault,
        release[:tejente_web][TejenteWeb.Composition][:vault]
      )
    )

    on_exit(fn ->
      for {app, key, value} <- before do
        if value,
          do: Application.put_env(app, key, value),
          else: Application.delete_env(app, key)
      end
    end)

    # not `:s3`: that key is the tag
    Map.put(start_server(), :vault, s3)
  end

  setup %{port: port, vault: vault} do
    on_exit(fn -> Application.put_env(:tejente_knowledge, S3Vault, vault) end)
    network = create_network(unique("vfl"), keeping())
    Process.put(:port, port)

    user = TejenteWeb.Test.AuthHelpers.create_user()
    add_member(network, user, "root", ["role:partner"])

    conn =
      TejenteWeb.Test.AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), user, @all, network)

    token = token(conn)

    {:ok, call: fn name, args -> call(port, token, network, name, args) end}
  end

  # projects keeps .txt files, so `ingest` can keep one with no language model
  defp keeping do
    rule = %{"fileType" => "txt", "keep" => "P1Y", "visibility" => "internal"}

    Enum.map(areas(), fn
      %{"id" => "projects"} = area -> put_in(area, ["policy", "retention"], [rule])
      area -> area
    end)
  end

  # nothing listens there: every request to S3 fails, the database still answers
  defp out_of_reach(vault) do
    s3 = %{vault[:s3] | endpoint: "http://127.0.0.1:1", retry_delay: 1}
    Application.put_env(:tejente_knowledge, S3Vault, Keyword.put(vault, :s3, s3))
  end

  defp back(vault), do: Application.put_env(:tejente_knowledge, S3Vault, vault)

  defp uuid, do: "req-" <> Base.encode16(:crypto.strong_rand_bytes(8))
  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  defp http(method, url, body \\ nil) do
    url = String.replace(url, ~r{^https?://[^/]+}, "http://127.0.0.1:#{Process.get(:port)}")
    url = String.to_charlist(url)

    request =
      case {method, body} do
        {:get, nil} -> {url, []}
        {_, nil} -> {url, [], ~c"application/octet-stream", ""}
        {_, body} -> {url, [], ~c"application/octet-stream", body}
      end

    {:ok, {{_, status, _}, _headers, response}} =
      :httpc.request(method, request, [timeout: 120_000], body_format: :binary)

    {status, response}
  end

  # the code, and a message that says to try again and nothing of where or how the files are kept
  defp assert_answer(error, code, vault) do
    assert %{"code" => ^code, "message" => message} = error
    assert message =~ "try again"

    for internal <- [vault[:s3].bucket, vault[:s3].prefix, "http", "S3", "vault_", "transport"],
        do: refute(message =~ internal)
  end

  defp mcp_answer(%{error?: true, body: %{"error" => error}}, code, vault),
    do: assert_answer(error, code, vault)

  defp http_answer({status, body}, expected, code, vault) do
    assert status == expected
    assert_answer(JSON.decode!(body)["error"], code, vault)
  end

  defp deposit(call, extra),
    do:
      call.(
        "custody",
        Map.merge(%{"action" => "deposit", "requestId" => uuid(), "area" => "projects"}, extra)
      )

  defp file(text),
    do: %{"content" => Base.encode64(text), "name" => "notes.txt", "mediaType" => "text/plain"}

  test "CU33 MCP answers vault_unavailable for a deposit, a proposal and an ingest, then keeps them",
       %{call: call, vault: vault} do
    deposit = %{"action" => "deposit", "requestId" => uuid(), "area" => "projects", "text" => "a"}

    propose = %{
      "requestId" => uuid(),
      "type" => "new",
      "area" => "projects",
      "text" => "The roof was checked",
      "source" => %{"location" => "drive://roof.txt", "file" => file("roof")}
    }

    ingest = %{
      "requestId" => uuid(),
      "area" => "projects",
      "extract" => false,
      "source" => %{"location" => "drive://notes.txt", "file" => file("notes")}
    }

    calls = [{"custody", deposit}, {"propose", propose}, {"ingest", ingest}]

    out_of_reach(vault)
    for {tool, args} <- calls, do: mcp_answer(call.(tool, args), "vault_unavailable", vault)

    back(vault)
    for {tool, args} <- calls, do: assert(%{error?: false} = call.(tool, args))
  end

  test "CU35 MCP answers content_unavailable for a text and a link, and counts no download",
       %{call: call, vault: vault} do
    assert %{body: %{"documentId" => text}} = deposit(call, %{"text" => "A plan"})
    assert %{body: %{"documentId" => link}} = deposit(call, %{"url" => "https://example.org/a"})

    out_of_reach(vault)

    for id <- [text, link] do
      answer = call.("custody", %{"action" => "get", "documentId" => id})
      mcp_answer(answer, "content_unavailable", vault)
    end

    back(vault)

    # only the one that could be read is counted
    assert %{error?: false, body: %{"text" => "A plan", "downloads" => [_]}} =
             call.("custody", %{"action" => "get", "documentId" => text})
  end

  test "CU33 an upload link answers vault_unavailable and serves again", %{
    call: call,
    vault: vault
  } do
    bytes = "Sent by a link"
    announce = %{"name" => "a.txt", "size" => byte_size(bytes), "sha256" => sha(bytes)}
    assert %{body: %{"uploadUrl" => url}} = deposit(call, announce)

    out_of_reach(vault)
    # the single link has answered a refused deposit with 422 since before
    http_answer(http(:put, url, bytes), 422, "vault_unavailable", vault)

    back(vault)
    assert {201, _} = http(:put, url, bytes)
  end

  test "CU33 CU35 a part, a completion and a download answer with their code, then work", %{
    call: call,
    vault: vault
  } do
    bytes = :binary.copy(<<0>>, @chunk) <> "tail"
    announce = %{"name" => "big.txt", "size" => byte_size(bytes), "sha256" => sha(bytes)}
    assert %{body: %{"partUrl" => part, "completeUrl" => complete}} = deposit(call, announce)
    parts = [binary_part(bytes, 0, @chunk), "tail"]

    send = fn ->
      for {piece, n} <- Enum.with_index(parts, 1),
          do: http(:put, String.replace(part, "{part}", "#{n}"), piece)
    end

    out_of_reach(vault)
    for answer <- send.(), do: http_answer(answer, 503, "vault_unavailable", vault)

    back(vault)
    assert [{200, _}, {200, _}] = send.()

    out_of_reach(vault)
    http_answer(http(:post, complete), 503, "vault_unavailable", vault)

    back(vault)
    assert {201, body} = http(:post, complete)
    id = JSON.decode!(body)["documentId"]

    assert %{body: %{"downloadUrl" => download}} =
             call.("custody", %{"action" => "get", "documentId" => id})

    out_of_reach(vault)
    http_answer(http(:get, download), 409, "content_unavailable", vault)

    back(vault)
    assert {200, ^bytes} = http(:get, download)
  end
end
