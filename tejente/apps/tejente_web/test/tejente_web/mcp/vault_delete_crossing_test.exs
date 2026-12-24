defmodule TejenteWeb.Mcp.VaultDeleteCrossingTest do
  # TN10: a part of an upload that arrives while its network is deleted leaves no file of it. The delete runs
  # between the checks of the request and the writing of the part.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, NetworkStatusSubscriber}
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, S3, S3Vault}
  alias Tejente.Knowledge.Test.S3Server
  alias Tejente.NetworksContracts.NetworkDeleted
  alias TejenteWeb.Test.AuthHelpers

  @all TejenteWeb.Test.McpHelpers.member_permissions()
  @chunk 4_000

  # what every vault below does first: delete the network, and say which process is serving the request
  defmodule Delete do
    def now(scope, vault) do
      :ok =
        NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: scope.network_id}, %{
          NetworkStatusSubscriber.deps(scope.network_id)
          | vault: vault
        })

      send(:persistent_term.get(__MODULE__), {:serving, self()})
    end
  end

  defmodule DeletingVault do
    # the disk vault, which deletes the network just before it opens a part
    def stage_open(scope, upload, number) do
      Delete.now(scope, DiskVault)
      DiskVault.stage_open(scope, upload, number)
    end

    defdelegate stage_sweep(scope, older_than), to: DiskVault
    defdelegate stage_write(handle, data), to: DiskVault
    defdelegate stage_close(handle), to: DiskVault
    defdelegate stage_abort(handle), to: DiskVault
    defdelegate stage_bind(scope, upload, document_id), to: DiskVault
    defdelegate purge(scope), to: DiskVault
  end

  defmodule RaisingVault do
    # the same, and the writing of what arrives then raises
    defdelegate stage_open(scope, upload, number), to: DeletingVault
    defdelegate stage_sweep(scope, older_than), to: DiskVault
    def stage_write(_handle, _data), do: raise("the writing of a part raises")
    defdelegate purge(scope), to: DiskVault
  end

  defmodule DeletingS3Vault do
    def stage_open(scope, upload, number) do
      Delete.now(scope, S3Vault)
      S3Vault.stage_open(scope, upload, number)
    end

    defdelegate stage_sweep(scope, older_than), to: S3Vault
    defdelegate stage_write(handle, data), to: S3Vault
    defdelegate stage_close(handle), to: S3Vault
    defdelegate stage_abort(handle), to: S3Vault
    defdelegate stage_bind(scope, upload, document_id), to: S3Vault
    defdelegate purge(scope), to: S3Vault
  end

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

  # a network, and the link of its part 1; from here on the server keeps parts in `vault`
  defp part_link(port, vault) do
    network = create_network(unique("vdc"), areas())
    user = AuthHelpers.create_user()
    add_member(network, user, "root", ["role:partner"])
    token = token(AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), user, @all, network))
    bytes = :binary.copy("x", @chunk) <> "tail"

    %{body: %{"partUrl" => part}} =
      call(port, token, network, "custody", %{
        "action" => "deposit",
        "requestId" => "req-" <> Base.encode16(:crypto.strong_rand_bytes(8)),
        "area" => "projects",
        "name" => "big.bin",
        "size" => byte_size(bytes),
        "sha256" => "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
      })

    composition = Application.get_env(:tejente_web, TejenteWeb.Composition)
    on_exit(fn -> Application.put_env(:tejente_web, TejenteWeb.Composition, composition) end)

    Application.put_env(
      :tejente_web,
      TejenteWeb.Composition,
      Keyword.put(composition, :vault, vault)
    )

    :persistent_term.put(Delete, self())
    url = String.replace(part, ~r{^https?://[^/]+}, "http://127.0.0.1:#{port}")
    {network, String.replace(url, "{part}", "1")}
  end

  defp put_whole(url) do
    request =
      {String.to_charlist(url), [], ~c"application/octet-stream", :binary.copy("x", @chunk)}

    {:ok, {{_, status, _}, _, _}} = :httpc.request(:put, request, [], body_format: :binary)
    status
  end

  test "TN12 a part that crosses the delete of its network leaves nothing on disk", %{
    port: port,
    vault_dir: vault_dir
  } do
    {network, url} = part_link(port, DeletingVault)
    put_whole(url)
    refute File.exists?(Path.join(vault_dir, network))
  end

  test "TN12 a part whose sender goes away leaves nothing of a deleted network", %{
    port: port,
    vault_dir: vault_dir
  } do
    {network, url} = part_link(port, DeletingVault)
    %{path: path} = URI.parse(url)
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

    :ok =
      :gen_tcp.send(socket, [
        "PUT #{path} HTTP/1.1\r\nhost: 127.0.0.1\r\nconnection: close\r\n",
        "content-length: #{@chunk}\r\n\r\n",
        "only the start"
      ])

    assert_receive {:serving, pid}, 10_000
    ref = Process.monitor(pid)
    :ok = :gen_tcp.close(socket)
    assert_receive {:DOWN, ^ref, _, _, _}, 70_000

    refute File.exists?(Path.join(vault_dir, network))
  end

  test "TN12 a part whose receiving raises leaves nothing of a deleted network", %{
    port: port,
    vault_dir: vault_dir
  } do
    {network, url} = part_link(port, RaisingVault)
    assert put_whole(url) == 500
    refute File.exists?(Path.join(vault_dir, network))
  end

  @tag :s3
  test "TN12 a part that crosses the delete of its network leaves nothing on S3", %{port: port} do
    config = S3Server.config()
    S3Server.ready!(config)
    before = Application.get_env(:tejente_knowledge, S3Vault)
    Application.put_env(:tejente_knowledge, S3Vault, s3: config)

    on_exit(fn ->
      if before,
        do: Application.put_env(:tejente_knowledge, S3Vault, before),
        else: Application.delete_env(:tejente_knowledge, S3Vault)
    end)

    {network, url} = part_link(port, DeletingS3Vault)
    # TN13: refused when it is announced, before the network is looked at again
    assert put_whole(url) == 404

    :ok = S3Vault.remove_pending(DateTime.add(DateTime.utc_now(), 86_400))
    assert S3.list(config, config.prefix) == {:ok, []}

    for table <- ~w(vault_parts vault_uploads vault_files) do
      assert %{rows: [[0]]} =
               Repo.query!("SELECT count(*) FROM knowledge.#{table} WHERE network_id = $1", [
                 network
               ])
    end
  end
end
