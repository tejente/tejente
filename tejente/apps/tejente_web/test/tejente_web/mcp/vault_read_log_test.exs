defmodule TejenteWeb.Mcp.VaultReadLogTest do
  # CU36 at the edges: a download by link and the completion of an upload of a damaged file leave one warning.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.Test.AuthHelpers

  @all TejenteWeb.Test.McpHelpers.member_permissions()
  @chunk 4_000

  setup_all do
    real_connections()
    dir = use_disk_vault()
    previous = Application.get_env(:tejente_knowledge, :overrides)

    Application.put_env(:tejente_knowledge, :overrides,
      custody_default_bytes: 100_000,
      custody_max_bytes: 100_000,
      custody_chunk_bytes: @chunk
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, :overrides, previous),
        else: Application.delete_env(:tejente_knowledge, :overrides)
    end)

    Map.put(start_server(), :vault_dir, dir)
  end

  setup %{port: port, vault_dir: vault_dir} do
    network = create_network(unique("vrl"), areas())
    user = AuthHelpers.create_user()
    add_member(network, user, "root", ["role:partner"])
    token = token(AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), user, @all, network))

    {:ok,
     call: fn args -> call(port, token, network, "custody", args) end,
     port: port,
     folder: Path.join(vault_dir, network)}
  end

  defp uuid, do: "req-" <> Base.encode16(:crypto.strong_rand_bytes(8))
  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  defp announce(call, bytes) do
    %{body: body} =
      call.(%{
        "action" => "deposit",
        "requestId" => uuid(),
        "area" => "projects",
        "name" => "secretplan.txt",
        "size" => byte_size(bytes),
        "sha256" => sha(bytes)
      })

    body
  end

  defp http(method, port, url, body \\ nil) do
    url = String.replace(url, ~r{^https?://[^/]+}, "http://127.0.0.1:#{port}")
    url = String.to_charlist(url)

    request =
      case {method, body} do
        {:get, nil} -> {url, []}
        {_, nil} -> {url, [], ~c"application/octet-stream", ""}
        {_, body} -> {url, [], ~c"application/octet-stream", body}
      end

    {:ok, {{_, status, _}, _headers, response}} =
      :httpc.request(method, request, [timeout: 60_000], body_format: :binary)

    {status, response}
  end

  defp damage(path) do
    bytes = File.read!(path)
    kept = binary_part(bytes, 0, byte_size(bytes) - 1)
    File.write!(path, kept <> <<Bitwise.bxor(:binary.last(bytes), 1)>>)
  end

  defp one_warning(log, label) do
    assert [_] = Regex.scan(~r/cannot be read: /, log)
    assert log =~ "vault file #{label} of network"
    assert log =~ "cannot be read: cannot_open"
    for hidden <- ["The roof", "secretplan"], do: refute(log =~ hidden)
  end

  test "CU36 a download by link of a damaged file warns once", %{
    call: call,
    port: port,
    folder: folder
  } do
    # not text: given by a link
    bytes = <<0>> <> "The roof was checked."
    %{"uploadUrl" => url} = announce(call, bytes)
    assert {201, body} = http(:put, port, url, bytes)
    id = JSON.decode!(body)["documentId"]
    %{body: %{"downloadUrl" => download}} = call.(%{"action" => "get", "documentId" => id})

    damage(
      Path.join(folder, "vault_" <> String.replace_prefix(sha(bytes), "sha256:", "") <> ".bin")
    )

    log =
      capture_log(fn ->
        assert {409, answer} = http(:get, port, download)
        assert JSON.decode!(answer)["error"]["code"] == "content_unavailable"
      end)

    one_warning(log, "vault_" <> String.replace_prefix(sha(bytes), "sha256:", ""))
  end

  test "CU36 a completion over a damaged part warns once", %{
    call: call,
    port: port,
    folder: folder
  } do
    bytes = :binary.copy("x", @chunk) <> "The roof was checked."
    %{"partUrl" => part, "completeUrl" => complete} = announce(call, bytes)

    for {piece, n} <- Enum.with_index([:binary.copy("x", @chunk), "The roof was checked."], 1) do
      assert {200, _} = http(:put, port, String.replace(part, "{part}", "#{n}"), piece)
    end

    [upload] = File.ls!(Path.join(folder, ".stage"))
    damage(Path.join([folder, ".stage", upload, "2.part"]))

    log =
      capture_log(fn ->
        assert {409, answer} = http(:post, port, complete)
        assert JSON.decode!(answer)["error"]["code"] == "content_unavailable"
      end)

    one_warning(log, "upload #{upload} part 2")
  end
end
