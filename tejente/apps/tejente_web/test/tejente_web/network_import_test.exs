defmodule TejenteWeb.NetworkImportTest do
  # The import of a whole network (SPRINT-181, ADR-158), on Postgres and the disk vault, through the adapters the
  # application runs with. The package is the one the export of SPRINT-180 makes. Real connections, and it
  # changes the environment of the node.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Exports.Application.{Prepare, Request, Status}
  alias Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Networks.Memberships.Application.AcceptInvitation
  alias Tejente.Networks.Networks.Application.ReadPackageRows
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias Tejente.Shared.NetworkPackage.Reader
  alias TejenteWeb.{Composition, Directory, NetworkImports}
  alias TejenteWeb.Test.{AuthHelpers, NoLeakWorld}

  @endpoint TejenteWeb.Endpoint

  setup_all do
    real_connections()
    takes_exports()
    use_disk_vault()
    server = start_server()

    workspace = Path.join(System.tmp_dir!(), "import-test-#{System.unique_integer([:positive])}")
    Application.put_env(:tejente_knowledge, :export_dir, workspace)

    on_exit(fn ->
      Application.delete_env(:tejente_knowledge, :export_dir)
      File.rm_rf!(workspace)
    end)

    world =
      NoLeakWorld.build(server.port,
        areas: ~w(publica comercial finanzas direccion),
        content: %{pub: :full, fin: :full, dir: :claim, res: :claim}
      )

    auditor = AuthHelpers.create_user()
    add_member(world.network, auditor, "auditor", [], true)

    package = package_of(world.network, auditor)

    %{world: world, source: world.network, auditor: auditor, package: package, port: server.port}
  end

  setup do
    %{instance: AuthHelpers.create_user(["instance_admin"])}
  end

  # -- helpers ------------------------------------------------------------------------------

  defp takes_exports do
    previous = Application.get_env(:tejente_web, Composition, [])

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.put(previous, :exports_off, false)
    )

    on_exit(fn -> Application.put_env(:tejente_web, Composition, previous) end)
  end

  # the bytes of the export of `network`
  defp package_of(network, user) do
    d = Composition.scheduled_deps(network)
    {:ok, %{id: id}} = Request.run(d, user.actor)
    :ok = Prepare.run(d, id)
    {:ok, exports} = Status.run(d, user.actor)
    assert %{state: :ready} = Enum.find(exports, &(&1.id == id))

    conn = init_test_session(build_conn(), %{"user_token" => user.token})
    conn = get(conn, "/n/#{network}/exports/#{id}/download")
    assert conn.status == 200
    conn.resp_body
  end

  defp upload(actor, bytes) do
    {:ok, job} =
      NetworkImports.start(actor, %{request_id: unique("imp"), size: byte_size(bytes)})

    for number <- 1..NetworkImport.parts(job) do
      offset = (number - 1) * NetworkImport.part_size()
      size = NetworkImport.part_size(job, number)
      :ok = NetworkImports.put_part(actor, job.id, number, binary_part(bytes, offset, size))
    end

    job
  end

  defp queued(actor, bytes, params) do
    job = upload(actor, bytes)
    {:ok, job} = NetworkImports.submit(actor, job.id, Map.put_new(params, :email, email()))
    job
  end

  defp email, do: "imported-#{System.unique_integer([:positive])}@example.com"

  defp run do
    case NetworkImports.run_once() do
      :idle -> :ok
      _ -> run()
    end
  end

  defp import!(actor, bytes, params) do
    job = queued(actor, bytes, params)
    run()
    {:ok, %{import: job}} = NetworkImports.status(actor, job.id)
    job
  end

  defp count(table, network) do
    [[n]] = Repo.query!("SELECT count(*) FROM #{table} WHERE network_id = $1", [network]).rows
    n
  end

  defp opened!(bytes) do
    path = Path.join(System.tmp_dir!(), "import-pkg-#{System.unique_integer([:positive])}.zip")
    File.write!(path, bytes)
    on_exit(fn -> File.rm(path) end)
    names = EctoPackageRows.collections() ++ ReadPackageRows.collections()
    {:ok, package} = Reader.open(path, collections: names)
    assert Reader.verify(package) == :ok
    package
  end

  defp lines(package, name) do
    {:ok, read} = Reader.reduce_collection(package, name, [], &[&1 | &2])
    Enum.reverse(read)
  end

  # -- the whole round ----------------------------------------------------------------------

  describe "a network exported and imported under another id" do
    setup %{package: package} do
      instance = AuthHelpers.create_user(["instance_admin"])
      copy = "copy-#{System.unique_integer([:positive])}"
      address = email()
      job = import!(instance.actor, package, %{network_id: copy, email: address})
      %{job: job, copy: copy, instance: instance, address: address}
    end

    test "NI5 every row and content of the package is in the new network",
         %{job: job, copy: copy, package: package, auditor: auditor} do
      assert {job.state, job.failure, job.detail} == {:done, nil, job.detail}
      assert job.network_id == copy

      original = opened!(package)

      for name <- EctoPackageRows.collections(), name != "knowledge.files" do
        written = original.manifest.collections[name]
        # the jobs of documents stop as they arrive; none is added
        assert count(name, copy) == written, name
      end

      # the copy exported again says what the package said
      member = "copy-admin"
      add_member(copy, auditor, member, [], true)
      again = opened!(package_of(copy, auditor))

      for name <- ~w(knowledge.claims knowledge.documents knowledge.files knowledge.cases
                     knowledge.work_items knowledge.subscriptions knowledge.workflow_follows
                     networks.roles networks.role_area_levels) do
        assert again.manifest.collections[name] == original.manifest.collections[name], name
      end

      strip = &Enum.map(&1, fn line -> Map.drop(line, ["network_id"]) end)

      assert strip.(lines(again, "knowledge.claims")) ==
               strip.(lines(original, "knowledge.claims"))

      assert lines(again, "knowledge.files") == lines(original, "knowledge.files")
    end

    test "NI11 the members wait, are named and have no access", %{copy: copy, job: job} do
      assert count("networks.memberships", copy) == 0
      assert count("networks.awaiting_members", copy) > 0

      {:ok, config, :active} = Composition.load_config(copy)
      assert %{awaiting: true} = config.actors["boss"]
      assert job.administrator
    end

    test "NI10 the administrator is invited by e-mail and joins",
         %{copy: copy, job: job, address: address, instance: instance} do
      assert [[^address, "instance-admin", "pending", true]] =
               Repo.query!(
                 "SELECT email, created_by, status, admin FROM networks.invitations " <>
                   "WHERE network_id = $1",
                 [copy]
               ).rows

      {:ok, %{link: link}} = NetworkImports.invite_administrator(instance.actor, job.id)
      "/invitations/" <> token = URI.parse(link).path

      person = AuthHelpers.create_user()

      assert {:ok, _} =
               AcceptInvitation.run(%{token: token, user_id: person.id, email: address})

      assert count("networks.memberships", copy) == 1
      assert Directory.names(person.actor, copy)[job.administrator]
    end

    test "NI1 the instance administrator gets no access to the network",
         %{copy: copy, instance: instance} do
      conn = init_test_session(build_conn(), %{"user_token" => instance.token})
      assert get(conn, "/n/#{copy}").status in [302, 403, 404]
    end
  end

  # -- who may ------------------------------------------------------------------------------

  test "NI1 only the instance administrator signed in imports", %{auditor: auditor} do
    ask = %{request_id: unique("imp"), size: 10}
    assert {:error, _} = NetworkImports.start(auditor.actor, ask)
    assert {:error, _} = NetworkImports.list(auditor.actor)
    assert {:error, _} = NetworkImports.start(nil, ask)
  end

  # -- what is refused ----------------------------------------------------------------------

  test "NI3 a network id that is taken is refused and nothing of it changes",
       %{instance: instance, package: package, source: source} do
    before = count("knowledge.claims", source)
    job = import!(instance.actor, package, %{})

    assert {job.state, job.failure} == {:failed, "network_id_taken"}
    assert count("knowledge.claims", source) == before
    {:ok, _, :active} = Composition.load_config(source)
  end

  test "NI3 what is not a package writes nothing", %{instance: instance} do
    job = import!(instance.actor, "not a zip at all", %{network_id: "never-1"})

    assert {job.state, job.failure} == {:failed, "invalid_package"}
    assert count("knowledge.claims", "never-1") == 0
    assert {:error, _} = Composition.load_config("never-1")
  end
end
