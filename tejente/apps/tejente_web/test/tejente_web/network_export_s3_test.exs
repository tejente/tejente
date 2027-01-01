defmodule TejenteWeb.NetworkExportS3Test do
  # The export of a whole network with the vault on S3 (SPRINT-180), with the configuration a release would take
  # and a real S3 server: one server makes it, any of them serves it, and it goes after seven days and with the
  # network.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Exports.Application.{Prepare, Request, Status, Sweep}
  alias Tejente.Knowledge.Exports.Infrastructure.{EctoExportStore, EctoPackageRows}

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    NetworkStatusSubscriber,
    Repo,
    S3,
    S3Vault
  }

  alias Tejente.Knowledge.Test.S3Server
  alias Tejente.Networks.Networks.Application.{DeleteNetwork, ReadPackageRows}
  alias Tejente.NetworksContracts.NetworkDeleted
  alias Tejente.Shared.Actor
  alias Tejente.Shared.NetworkPackage.Reader
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.{AuthHelpers, Instance, VaultStart}

  @endpoint TejenteWeb.Endpoint
  @moduletag :s3

  defmodule Later do
    @moduledoc false
    def now(_scope), do: DateTime.add(DateTime.utc_now(), 7 * 86_400 + 60)
  end

  setup_all do
    real_connections()
    prefix = "web-" <> Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)

    release =
      prefix
      |> S3Server.environment()
      |> Map.put("TEJENTE_VAULT_DIR", "")
      |> VaultStart.read()

    s3 = release[:tejente_knowledge][S3Vault][:s3]
    S3Server.ready!(s3)

    keys = for key <- [S3Vault, DiskVault, :vault], do: {:tejente_knowledge, key}
    keys = keys ++ [{:tejente_web, TejenteWeb.Composition}]
    before = for {app, key} <- keys, do: {app, key, Application.get_env(app, key)}

    Application.put_env(:tejente_knowledge, S3Vault, release[:tejente_knowledge][S3Vault])
    # the key of the instance is read from here whatever the storage
    Application.put_env(:tejente_knowledge, DiskVault, key: :crypto.strong_rand_bytes(32))
    Application.put_env(:tejente_knowledge, :vault, S3Vault)

    Application.put_env(
      :tejente_web,
      TejenteWeb.Composition,
      # the jobs are off in tests: asking must not be refused for that
      Keyword.merge(Application.get_env(:tejente_web, TejenteWeb.Composition, []),
        vault: S3Vault,
        exports_off: false
      )
    )

    on_exit(fn ->
      for {app, key, value} <- before do
        if value,
          do: Application.put_env(app, key, value),
          else: Application.delete_env(app, key)
      end
    end)

    # not `:s3`: the tag of the module has that name
    Map.put(start_server(), :bucket, s3)
  end

  setup %{port: port} do
    network = create_network(unique("s3x"))
    admin = AuthHelpers.create_user()
    add_member(network, admin, "boss", [], true)
    token = member(network, "writer", :person, ["role:partner"], nil, true)

    %{error?: false} =
      call(port, token, network, "custody", %{
        "action" => "deposit",
        "requestId" => unique("req"),
        "area" => "projects",
        "title" => "plan",
        "name" => "plan.md",
        "text" => "a very private plan of the house"
      })

    d = deps(network)
    {:ok, %{id: id}} = Request.run(d, admin.actor)
    :ok = Prepare.run(d, id)
    {:ok, [%{state: :ready}]} = Status.run(d, admin.actor)
    %{network: network, admin: admin, id: id}
  end

  defp deps(network), do: Composition.scheduled_deps(network)

  defp download(user, network, id),
    do:
      get(
        init_test_session(build_conn(), %{"user_token" => user.token}),
        "/n/#{network}/exports/#{id}/download"
      )

  defp count(table, network) do
    [[n]] = Repo.query!("SELECT count(*) FROM #{table} WHERE network_id = $1", [network]).rows
    n
  end

  # the keys of the network in the bucket
  defp objects(s3, network) do
    {:ok, keys} =
      S3.list(s3, Path.join([s3.prefix, network, ""]) |> String.trim_leading("/"))

    keys
  end

  # what the cleaner does a while later, as if a day had passed
  defp remove_pending,
    do: :ok = S3Vault.remove_pending(DateTime.add(DateTime.utc_now(), 86_400))

  defp lines(package, name) do
    {:ok, read} = Reader.reduce_collection(package, name, [], &[&1 | &2])
    read
  end

  test "NX3 NX6 NX10 on S3 the package is made, kept sealed and downloaded whole",
       %{network: network, admin: admin, id: id} do
    conn = download(admin, network, id)
    assert conn.status == 200

    path = Path.join(System.tmp_dir!(), "export-s3-#{System.unique_integer([:positive])}.zip")
    File.write!(path, conn.resp_body)
    on_exit(fn -> File.rm(path) end)

    collections = EctoPackageRows.collections() ++ ReadPackageRows.collections()
    {:ok, package} = Reader.open(path, collections: collections)
    assert Reader.verify(package) == :ok
    assert package.manifest.collections["knowledge.documents"] == 1
    assert package.manifest.collections["knowledge.files"] == 1

    for name <- collections, name not in ["knowledge.files", "networks.networks"] do
      assert package.manifest.collections[name] == length(lines(package, name)), name
      assert package.manifest.collections[name] == count(name, network), name
    end

    for document <- lines(package, "knowledge.documents"),
        version <- document["data"]["f"]["versions"] |> List.wrap(),
        "vault_" <> sha <- [(version["$am"] || version["f"] || %{})["vault_ref"]] do
      assert {:ok, bytes} = Reader.reduce_file(package, sha, "", &(&2 <> &1))
      assert Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) == sha
    end
  end

  test "NX8 on S3 two servers keep one export and either serves it",
       %{network: network, admin: admin, bucket: s3} do
    other = Instance.start([])
    on_exit(fn -> Instance.stop(other) end)
    remove_pending()
    before = length(objects(s3, network))

    d = deps(network)
    {:ok, %{id: id}} = Request.run(d, admin.actor)
    theirs = :peer.call(other.peer, Composition, :scheduled_deps, [network], 60_000)

    here = Task.async(fn -> Prepare.run(d, id) end)

    there =
      Task.async(fn -> :peer.call(other.peer, Prepare, :run, [theirs, id], 120_000) end)

    assert Enum.sort([Task.await(here, 120_000), Task.await(there, 120_000)]) in [
             [:busy, :ok],
             [:ok, :ok]
           ]

    assert {:ok, [%{id: ^id, state: :ready, size: size}]} = Status.run(d, admin.actor)
    # the one before is replaced and removed: as many objects as there were
    remove_pending()
    assert length(objects(s3, network)) == before
    assert length(objects(s3, network)) == count("knowledge.vault_files", network)

    conn = :peer.call(other.peer, Phoenix.ConnTest, :build_conn, [])

    conn =
      :peer.call(other.peer, Plug.Test, :init_test_session, [
        conn,
        %{"user_token" => admin.token}
      ])

    conn =
      :peer.call(
        other.peer,
        Phoenix.ConnTest,
        :dispatch,
        [conn, @endpoint, :get, "/n/#{network}/exports/#{id}/download", nil],
        120_000
      )

    assert conn.status == 200
    assert byte_size(conn.resp_body) == size
  end

  test "NX9 on S3 neither file nor row stays after seven days",
       %{network: network, admin: admin, id: id, bucket: s3} do
    d = deps(network)
    ref = EctoExportStore.get(d.scope, id).ref
    assert d.vault.exists?(d.scope, ref)
    remove_pending()
    before = length(objects(s3, network))

    :ok = Sweep.run(%{d | clock: Later})
    remove_pending()

    assert length(objects(s3, network)) == before - 1

    refute d.vault.exists?(d.scope, ref)
    assert count("knowledge.network_exports", network) == 0
    assert download(admin, network, id).status == 404
  end

  test "NX9 on S3 neither file nor row stays once the network is deleted",
       %{network: network, id: id, bucket: s3} do
    d = deps(network)
    ref = EctoExportStore.get(d.scope, id).ref

    {:ok, _} =
      DeleteNetwork.run(%{actor: Actor.user("root", ~w(networks.network.delete)), id: network})

    :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: network})

    refute d.vault.exists?(d.scope, ref)
    assert count("knowledge.network_exports", network) == 0
    assert count("knowledge.vault_files", network) == 0
    remove_pending()
    assert objects(s3, network) == []
  end
end
