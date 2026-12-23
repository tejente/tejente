defmodule TejenteWeb.Mcp.VaultDeleteCrossingTest do
  # TN10: a part of an upload that arrives while its network is deleted leaves no file of it. The delete runs
  # between the checks of the request and the writing of the part.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, NetworkStatusSubscriber}
  alias Tejente.NetworksContracts.NetworkDeleted
  alias TejenteWeb.Test.AuthHelpers

  @all TejenteWeb.Test.McpHelpers.member_permissions()
  @chunk 4_000

  defmodule DeletingVault do
    # the disk vault, which deletes the network just before it opens a part
    def stage_open(scope, upload, number) do
      :ok =
        NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: scope.network_id}, %{
          NetworkStatusSubscriber.deps(scope.network_id)
          | vault: DiskVault
        })

      DiskVault.stage_open(scope, upload, number)
    end

    defdelegate stage_sweep(scope, older_than), to: DiskVault
    defdelegate stage_write(handle, data), to: DiskVault
    defdelegate stage_close(handle), to: DiskVault
    defdelegate stage_abort(handle), to: DiskVault
    defdelegate stage_bind(scope, upload, document_id), to: DiskVault
    defdelegate purge(scope), to: DiskVault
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

  test "TN10 a part that crosses the delete of its network leaves nothing on disk", %{
    port: port,
    vault_dir: vault_dir
  } do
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
      Keyword.put(composition, :vault, DeletingVault)
    )

    url = String.replace(part, ~r{^https?://[^/]+}, "http://127.0.0.1:#{port}")
    url = url |> String.replace("{part}", "1") |> String.to_charlist()
    request = {url, [], ~c"application/octet-stream", :binary.copy("x", @chunk)}
    {:ok, _} = :httpc.request(:put, request, [], body_format: :binary)

    refute File.exists?(Path.join(vault_dir, network))
  end
end
