defmodule TejenteWeb.Mcp.CustodyS3MemoryTest do
  # CU21, AD9: with the vault on S3 a part is never held whole in memory, neither as it arrives nor as it is
  # sent on. Over the stub: what is measured is the server and its HTTP client, not the store.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers
  import TejenteWeb.Test.Memory, only: [peak: 2]

  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, S3Vault}
  alias Tejente.Knowledge.Test.S3Stub

  @all Tejente.Knowledge.Shared.Application.Permissions.permissions()
  @part 20_000_000

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    keys = [
      {:tejente_knowledge, DiskVault},
      {:tejente_knowledge, S3Vault},
      {:tejente_knowledge, :overrides},
      {:tejente_web, TejenteWeb.Composition}
    ]

    before = for {app, key} <- keys, do: {app, key, Application.get_env(app, key)}

    on_exit(fn ->
      for {app, key, value} <- before do
        if value,
          do: Application.put_env(app, key, value),
          else: Application.delete_env(app, key)
      end
    end)

    Application.put_env(:tejente_knowledge, DiskVault, key: :binary.copy(<<7>>, 32))
    Application.put_env(:tejente_knowledge, S3Vault, s3: S3Stub.start().config)

    Application.put_env(:tejente_knowledge, :overrides,
      custody_default_bytes: 100_000_000,
      custody_max_bytes: 100_000_000,
      custody_chunk_bytes: @part
    )

    composition = Application.get_env(:tejente_web, TejenteWeb.Composition, [])

    Application.put_env(
      :tejente_web,
      TejenteWeb.Composition,
      Keyword.put(composition, :vault, S3Vault)
    )

    network = create_network(unique("s3m"), areas())
    user = TejenteWeb.Test.AuthHelpers.create_user(["admin"])
    add_member(network, user, "root", ["role:partner"])

    conn =
      TejenteWeb.Test.AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), user, @all, network)

    {:ok, token: token(conn), network: network, port: port}
  end

  # Mint in the test process: a client of `:httpc` would be under the supervisor that is measured. The body
  # goes as the connection takes it.
  defp put(url, port, body) do
    {:ok, conn} = Mint.HTTP.connect(:http, "127.0.0.1", port, mode: :passive)
    length = [{"content-length", Integer.to_string(byte_size(body))}]
    {:ok, conn, ref} = Mint.HTTP.request(conn, "PUT", URI.parse(url).path, length, :stream)
    conn = send_body(conn, ref, body)
    {:ok, conn} = Mint.HTTP.stream_request_body(conn, ref, :eof)
    status(conn, ref)
  end

  defp send_body(conn, _ref, <<>>), do: conn

  defp send_body(conn, ref, <<piece::binary-size(1_000_000), rest::binary>>) do
    {:ok, conn} = Mint.HTTP.stream_request_body(conn, ref, piece)
    send_body(conn, ref, rest)
  end

  defp status(conn, ref) do
    {:ok, conn, responses} = Mint.HTTP.recv(conn, 0, 120_000)

    case Enum.find(responses, &match?({:status, ^ref, _}, &1)) do
      {:status, _, status} ->
        Mint.HTTP.close(conn)
        status

      nil ->
        status(conn, ref)
    end
  end

  test "CU21 AD9 receiving a part of 20 MB and sending it to S3 never holds it whole", w do
    data = :binary.copy(<<3>>, @part)

    assert %{error?: false, body: link} =
             call(w.port, w.token, w.network, "custody", %{
               "action" => "deposit",
               "requestId" => unique("req"),
               "area" => "projects",
               "name" => "big.bin",
               "size" => 2 * @part,
               "sha256" =>
                 "sha256:" <> Base.encode16(:crypto.hash(:sha256, [data, data]), case: :lower)
             })

    url = fn n -> String.replace(link["partUrl"], "{part}", Integer.to_string(n)) end
    # once, so the processes of the connections exist
    assert put(url.(1), w.port, data) == 200

    # the server and the client it sends to S3 with: the stub is under neither
    {status, held} =
      peak([w.server, :httpc_handler_sup], fn -> put(url.(2), w.port, data) end)

    IO.puts("\n  peak memory for a part of 20 MB sent to S3: #{div(held, 1_000)} kB")
    assert status == 200

    # Buffers take about 5 MB, whatever the part; a part held whole is at least a part above them. The bound is
    # between both, told in the part, so that it does not depend on the buffers of one system.
    assert held < div(@part * 3, 4)
  end
end
