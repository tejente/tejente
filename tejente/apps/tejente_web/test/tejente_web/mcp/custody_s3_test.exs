defmodule TejenteWeb.Mcp.CustodyS3Test do
  # AD7: custody over HTTP with `TEJENTE_VAULT_BACKEND=s3`, through a real server, the configuration a
  # release would take from those variables and a real S3 server.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, S3, S3Vault}
  alias Tejente.Knowledge.Test.S3Server
  alias TejenteWeb.Test.VaultStart

  @moduletag :s3
  @all Tejente.Knowledge.Shared.Application.Permissions.permissions()

  setup_all do
    real_connections()
    prefix = "web-" <> Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)

    release =
      prefix
      |> S3Server.environment()
      # AD9: with S3 the release needs no directory of the disk vault
      |> Map.put("TEJENTE_VAULT_DIR", "")
      |> VaultStart.read()

    s3 = release[:tejente_knowledge][S3Vault][:s3]
    S3Server.ready!(s3)

    before = [
      {:tejente_knowledge, DiskVault},
      {:tejente_knowledge, S3Vault},
      {:tejente_web, TejenteWeb.Composition}
    ]

    before = for {app, key} <- before, do: {app, key, Application.get_env(app, key)}

    Application.put_env(:tejente_knowledge, DiskVault, release[:tejente_knowledge][DiskVault])
    Application.put_env(:tejente_knowledge, S3Vault, release[:tejente_knowledge][S3Vault])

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
    Map.put(start_server(), :store, s3)
  end

  setup %{port: port} do
    network = create_network(unique("s3c"), areas())
    Process.put(:port, port)

    user = TejenteWeb.Test.AuthHelpers.create_user(["admin"])
    add_member(network, user, "root", ["role:partner"])

    conn =
      TejenteWeb.Test.AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), user, @all, network)

    token = token(conn)

    call = fn args -> call(port, token, network, "custody", args) end
    {:ok, call: call, network: network}
  end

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

  defp deposit(call, extra) do
    call.(Map.merge(%{"action" => "deposit", "requestId" => uuid(), "area" => "projects"}, extra))
  end

  defp download(call, id) do
    assert %{error?: false, body: %{"downloadUrl" => url}} =
             call.(%{"action" => "get", "documentId" => id})

    http(:get, url)
  end

  defp objects(s3, network) do
    {:ok, keys} = S3.list(s3, "#{s3.prefix}/#{network}/")
    keys
  end

  defp retire(call, id),
    do: call.(%{"action" => "retire", "documentId" => id, "requestId" => uuid()})

  test "AD7 a file is deposited, downloaded and retired, and its object goes", %{
    call: call,
    network: network,
    store: s3
  } do
    bytes = <<0, 1, 2, 250, 251>> <> :crypto.strong_rand_bytes(1000)

    assert %{error?: false, body: %{"documentId" => id}} =
             deposit(call, %{
               "title" => "a.bin",
               "file" => %{
                 "content" => Base.encode64(bytes),
                 "name" => "a.bin",
                 "mediaType" => "application/octet-stream"
               }
             })

    assert [object] = objects(s3, network)
    assert {:ok, _, _, raw} = S3.get(s3, object)
    assert :binary.match(raw, binary_part(bytes, 5, 32)) == :nomatch
    assert {200, ^bytes} = download(call, id)

    assert %{error?: false} = retire(call, id)
    :ok = S3Vault.remove_pending()
    assert objects(s3, network) == []

    assert %{error?: true} = call.(%{"action" => "get", "documentId" => id})
  end

  test "AD7 a text is deposited and read back", %{call: call} do
    assert %{error?: false, body: %{"documentId" => id}} =
             deposit(call, %{"title" => "Plan", "text" => "# Plan\n\nIn a bucket."})

    assert %{body: %{"text" => "# Plan\n\nIn a bucket."}} =
             call.(%{"action" => "get", "documentId" => id})
  end

  test "AD7 a file sent by a signed link, and one sent in parts, come back whole", %{
    call: call,
    network: network,
    store: s3
  } do
    previous = Application.get_env(:tejente_knowledge, :overrides)

    Application.put_env(:tejente_knowledge, :overrides,
      custody_default_bytes: 50_000_000,
      custody_max_bytes: 50_000_000,
      custody_chunk_bytes: 6_000_000
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, :overrides, previous),
        else: Application.delete_env(:tejente_knowledge, :overrides)
    end)

    single = :crypto.strong_rand_bytes(5_000_000)

    assert %{error?: false, body: %{"uploadUrl" => url}} =
             deposit(call, %{
               "name" => "one.bin",
               "size" => byte_size(single),
               "sha256" => sha(single)
             })

    assert {201, body} = http(:put, url, single)
    %{"documentId" => first} = JSON.decode!(body)
    assert {200, ^single} = download(call, first)

    big = :crypto.strong_rand_bytes(13_000_000)

    assert %{error?: false, body: %{"partUrl" => part_url, "completeUrl" => complete} = link} =
             deposit(call, %{"name" => "big.bin", "size" => byte_size(big), "sha256" => sha(big)})

    assert link["parts"] == 3

    for n <- 1..3 do
      size = min(6_000_000, byte_size(big) - (n - 1) * 6_000_000)
      part = binary_part(big, (n - 1) * 6_000_000, size)
      assert {200, _} = http(:put, String.replace(part_url, "{part}", "#{n}"), part)
    end

    assert {201, body} = http(:post, complete)
    %{"documentId" => second, "sha256" => hash} = JSON.decode!(body)
    assert hash == sha(big)
    assert {200, ^big} = download(call, second)
    # the parts were objects of the bucket too, and go once the file is kept
    :ok = S3Vault.remove_pending()
    assert length(objects(s3, network)) == 2
  end
end
