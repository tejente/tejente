defmodule TejenteWeb.NetworkImportStorageTest do
  # NI15 (SPRINT-181): a network goes from any storage to any other with its documents inside the zip. Origin and
  # destination have a vault of their own (folder or bucket prefix, and key), and the origin network and its
  # files are gone before the import. The cases with S3 carry the `:s3` tag and need a real S3 server.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Documents.Application.{Deposit, GetDocument}
  alias Tejente.Knowledge.Exports.Application.{Prepare, Request, Status}
  alias Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    NetworkStatusSubscriber,
    Repo,
    S3Vault
  }

  alias Tejente.Knowledge.Test.S3Server
  alias Tejente.Networks.Networks.Application.{DeleteNetwork, ReadPackageRows}
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias Tejente.NetworksContracts.NetworkDeleted
  alias Tejente.Shared.Actor
  alias Tejente.Shared.NetworkPackage.Reader
  alias TejenteWeb.{Composition, NetworkImports}
  alias TejenteWeb.Test.{AuthHelpers, ImportHelpers, NoLeakWorld, VaultStart}

  @endpoint TejenteWeb.Endpoint

  setup_all do
    real_connections()
    %{port: start_server().port}
  end

  setup do
    keys = [
      {:tejente_knowledge, DiskVault},
      {:tejente_knowledge, S3Vault},
      {:tejente_knowledge, :vault},
      {:tejente_web, Composition}
    ]

    before = for {app, key} <- keys, do: {app, key, Application.get_env(app, key)}

    on_exit(fn ->
      for {app, key, value} <- before do
        if is_nil(value),
          do: Application.delete_env(app, key),
          else: Application.put_env(app, key, value)
      end
    end)

    :ok
  end

  # -- the two storages -----------------------------------------------------------------------

  # a vault of its own, and what of it must never show in a package
  defp storage(:disk) do
    dir = Path.join(System.tmp_dir!(), "matrix-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    config = [dir: dir, key: :crypto.strong_rand_bytes(32)]
    %{vault: DiskVault, config: config, dir: dir, names: [dir, "DiskVault"]}
  end

  defp storage(:s3) do
    prefix = "matrix-" <> Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)

    release =
      prefix
      |> S3Server.environment()
      |> Map.put("TEJENTE_VAULT_DIR", "")
      |> VaultStart.read()

    config = release[:tejente_knowledge][S3Vault]
    s3 = config[:s3]
    S3Server.ready!(s3)

    %{
      vault: S3Vault,
      config: config,
      key: :crypto.strong_rand_bytes(32),
      dir: nil,
      names: [prefix, s3.bucket, s3.endpoint, "S3Vault"]
    }
  end

  defp use!(storage) do
    Application.put_env(:tejente_knowledge, storage.vault, storage.config)

    # the key of an instance is read from here whatever its storage, and each side has its own
    if storage.vault == S3Vault,
      do: Application.put_env(:tejente_knowledge, DiskVault, key: storage.key)

    Application.put_env(:tejente_knowledge, :vault, storage.vault)
    composition = Application.get_env(:tejente_web, Composition, [])

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.merge(composition, vault: storage.vault, exports_off: false)
    )
  end

  # -- the network ----------------------------------------------------------------------------

  defp documents do
    [
      {"plan.md", "text/markdown", "# a very private plan of the house\n"},
      {"ground floor.pdf", "application/pdf", "%PDF-1.7\n" <> :crypto.strong_rand_bytes(4096)},
      # more than one block of the vault
      {"survey.bin", "application/octet-stream", :crypto.strong_rand_bytes(3_000_000)}
    ]
  end

  # the network of the no-leak tests, which has something of every area of work, and these documents
  defp origin(port) do
    world =
      NoLeakWorld.build(port,
        areas: ~w(publica comercial finanzas direccion),
        content: %{pub: :full, fin: :full, dir: :claim, res: :claim}
      )

    network = world.network
    admin = AuthHelpers.create_user()
    add_member(network, admin, "mover", ["role:partner"], true)
    d = Composition.scheduled_deps(network)

    deposited =
      for {name, media_type, content} <- documents() do
        cmd = %{
          request_id: unique("dep"),
          area: "publica",
          title: name,
          file: %{content: content, name: name, media_type: media_type}
        }

        {:ok, %{document_id: id}} = Deposit.run(d, "mover", cmd)
        {id, name, media_type, content}
      end

    %{network: network, admin: admin, documents: deposited}
  end

  defp package_of(network, user) do
    d = Composition.scheduled_deps(network)
    {:ok, %{id: id}} = Request.run(d, user.actor)
    :ok = Prepare.run(d, id)
    {:ok, [%{state: :ready}]} = Status.run(d, user.actor)
    conn = init_test_session(build_conn(), %{"user_token" => user.token})
    conn = get(conn, "/n/#{network}/exports/#{id}/download")
    assert conn.status == 200
    conn.resp_body
  end

  # what the records of the origin vault hold that is of that backend only
  defp records(network) do
    %{rows: rows} =
      Repo.query!(
        "SELECT object_key, wrapped_key FROM knowledge.vault_files WHERE network_id = $1",
        [network]
      )

    for [object_key, wrapped] <- rows,
        value <- [object_key, wrapped],
        is_binary(value),
        form <- [value, Base.encode64(value), Base.encode16(value, case: :lower)],
        do: form
  end

  defp delete_origin(network, storage) do
    {:ok, _} =
      DeleteNetwork.run(%{actor: Actor.user("root", ~w(networks.network.delete)), id: network})

    :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: network})

    if storage.vault == S3Vault,
      do: :ok = S3Vault.remove_pending(DateTime.add(DateTime.utc_now(), 86_400))

    if storage.dir, do: File.rm_rf!(storage.dir)
  end

  defp import!(bytes, copy) do
    instance = AuthHelpers.create_user(["instance_admin"])
    ask = %{request_id: unique("imp"), size: byte_size(bytes)}
    {:ok, job} = NetworkImports.start(instance.actor, ask)

    for number <- 1..NetworkImport.parts(job) do
      offset = (number - 1) * NetworkImport.part_size()
      size = NetworkImport.part_size(job, number)
      part = binary_part(bytes, offset, size)
      :ok = NetworkImports.put_part(instance.actor, job.id, number, part)
    end

    email = "matrix-#{System.unique_integer([:positive])}@example.com"
    {:ok, _} = NetworkImports.submit(instance.actor, job.id, %{email: email, network_id: copy})
    run()
    {:ok, %{import: job}} = NetworkImports.status(instance.actor, job.id)
    assert {job.state, job.failure, job.detail} == {:done, nil, job.detail}
  end

  defp run do
    case NetworkImports.run_once() do
      :idle -> :ok
      _ -> run()
    end
  end

  # every entry of the zip, unpacked
  defp entries(bytes) do
    dir = Path.join(System.tmp_dir!(), "matrix-zip-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    path = Path.join(dir, "package.zip")
    File.write!(path, bytes)
    names = EctoPackageRows.collections() ++ ReadPackageRows.collections()
    {:ok, package} = Reader.open(path, collections: names)
    assert Reader.verify(package) == :ok

    out = Path.join(dir, "out")
    {_, 0} = System.cmd("unzip", ["-q", path, "-d", out])

    files =
      for file <- Path.wildcard(Path.join(out, "**"), match_dot: true),
          File.regular?(file),
          into: %{},
          do: {Path.relative_to(file, out), File.read!(file)}

    {package, files}
  end

  # -- the matrix -----------------------------------------------------------------------------

  for from <- [:disk, :s3], to <- [:disk, :s3] do
    if :s3 in [from, to], do: @tag(:s3)

    test "NI15 a network of #{from} storage is imported in #{to} storage with its documents",
         context do
      round_trip(context.port, unquote(from), unquote(to))
    end
  end

  defp round_trip(port, from, to) do
    origin_storage = storage(from)
    use!(origin_storage)
    workspace = Path.join(System.tmp_dir!(), "matrix-work-#{System.unique_integer([:positive])}")
    Application.put_env(:tejente_knowledge, :export_dir, workspace)

    on_exit(fn ->
      Application.delete_env(:tejente_knowledge, :export_dir)
      File.rm_rf!(workspace)
    end)

    source = origin(port)
    backend_only = records(source.network) ++ origin_storage.names
    if from == :s3, do: assert(length(backend_only) > length(origin_storage.names))

    bytes = package_of(source.network, source.admin)
    {package, files} = entries(bytes)

    # the bytes of every document are in the zip, under their hash
    for {_id, _name, _type, content} <- source.documents do
      sha = Base.encode16(:crypto.hash(:sha256, content), case: :lower)
      assert files["files/" <> sha] == content
    end

    # and nothing of where they were kept
    for {entry, content} <- files, secret <- backend_only do
      refute String.contains?(content, secret), "#{entry} names something of the origin storage"
    end

    delete_origin(source.network, origin_storage)
    destination = storage(to)
    use!(destination)
    copy = unique("to")
    import!(bytes, copy)

    # NI5: exporting the copy again gives the same files and documents
    again = AuthHelpers.create_user()
    add_member(copy, again, "copy-admin", [], true)
    {package_again, _} = entries(package_of(copy, again))
    assert ImportHelpers.lines(package, "knowledge.files") != []

    assert ImportHelpers.differences(
             package,
             source.network,
             package_again,
             copy,
             "copy-admin"
           ) == []

    d = Composition.scheduled_deps(copy)

    for {id, name, media_type, content} <- source.documents do
      cmd = %{document_id: id, version: nil}
      assert {:ok, got} = GetDocument.run(d, "mover", cmd, %{content: :stream})
      assert {got.name, got.media_type} == {name, media_type}
      assert Enum.join(got.stream) == content
    end
  end
end
