defmodule TejenteWeb.NetworkImportS3Test do
  # The round trip between backends (SPRINT-181): exported from a vault on disk and imported into one on S3, and
  # the other way round, with a real S3 server. The parts of the upload and the files of the network go to the
  # backend of the instance that imports.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Exports.Application.{Prepare, Request, Status}
  alias Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, S3Vault}
  alias Tejente.Knowledge.Test.S3Server
  alias Tejente.Networks.Networks.Application.ReadPackageRows
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias Tejente.Shared.NetworkPackage.Reader
  alias TejenteWeb.{Composition, NetworkImports}
  alias TejenteWeb.Test.{AuthHelpers, VaultStart}

  @endpoint TejenteWeb.Endpoint
  @moduletag :s3

  setup_all do
    real_connections()
    use_disk_vault()
    prefix = "web-" <> Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)

    release =
      prefix
      |> S3Server.environment()
      |> Map.put("TEJENTE_VAULT_DIR", "")
      |> VaultStart.read()

    S3Server.ready!(release[:tejente_knowledge][S3Vault][:s3])

    keys = [
      {:tejente_knowledge, S3Vault},
      {:tejente_knowledge, :vault},
      {:tejente_web, Composition}
    ]

    before = for {app, key} <- keys, do: {app, key, Application.get_env(app, key)}
    Application.put_env(:tejente_knowledge, S3Vault, release[:tejente_knowledge][S3Vault])

    on_exit(fn ->
      for {app, key, value} <- before do
        if value,
          do: Application.put_env(app, key, value),
          else: Application.delete_env(app, key)
      end
    end)

    Map.put(start_server(), :composition, Application.get_env(:tejente_web, Composition, []))
  end

  defp vault!(composition, vault) do
    Application.put_env(:tejente_knowledge, :vault, vault)

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.merge(composition, vault: vault, exports_off: false)
    )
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

  defp run do
    case NetworkImports.run_once() do
      :idle -> :ok
      _ -> run()
    end
  end

  defp import!(bytes, copy) do
    instance = AuthHelpers.create_user(["instance_admin"])

    {:ok, job} =
      NetworkImports.start(instance.actor, %{request_id: unique("r"), size: byte_size(bytes)})

    for number <- 1..NetworkImport.parts(job) do
      offset = (number - 1) * NetworkImport.part_size()
      size = NetworkImport.part_size(job, number)

      :ok =
        NetworkImports.put_part(instance.actor, job.id, number, binary_part(bytes, offset, size))
    end

    email = "s3-#{System.unique_integer([:positive])}@example.com"
    {:ok, _} = NetworkImports.submit(instance.actor, job.id, %{email: email, network_id: copy})
    run()
    {:ok, %{import: job}} = NetworkImports.status(instance.actor, job.id)
    assert job.state == :done
  end

  defp files(bytes) do
    path = Path.join(System.tmp_dir!(), "import-s3-#{System.unique_integer([:positive])}.zip")
    File.write!(path, bytes)
    on_exit(fn -> File.rm(path) end)
    names = EctoPackageRows.collections() ++ ReadPackageRows.collections()
    {:ok, package} = Reader.open(path, collections: names)
    assert Reader.verify(package) == :ok

    {:ok, lines} = Reader.reduce_collection(package, "knowledge.files", [], &[&1 | &2])
    {Enum.sort(lines), package.manifest.collections}
  end

  for {from, to} <- [{DiskVault, S3Vault}, {S3Vault, DiskVault}] do
    test "NI6 exported from #{inspect(from)} and imported into #{inspect(to)} it keeps its contents",
         %{port: port, composition: composition} do
      vault!(composition, unquote(from))
      network = create_network(unique("s3i"))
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

      package = package_of(network, admin)
      vault!(composition, unquote(to))
      copy = unique("s3c")
      import!(package, copy)

      again = AuthHelpers.create_user()
      add_member(copy, again, "copy-admin", [], true)
      {was_files, was} = files(package)
      {is_files, is} = files(package_of(copy, again))

      assert is_files == was_files
      assert is["knowledge.documents"] == was["knowledge.documents"]
    end
  end
end
