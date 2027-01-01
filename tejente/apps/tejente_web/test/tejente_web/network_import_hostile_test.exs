defmodule TejenteWeb.NetworkImportHostileTest do
  # The package is written by somebody else (NI3, NI4; SPRINT-181, ADR-158): each case takes the export of a
  # real network, changes one thing and imports it. Nothing may be written.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Cases.Application.Start
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Exports.Application.{Prepare, Request, Status}
  alias Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias Tejente.Networks.Networks.Application.ReadPackageRows
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias Tejente.Shared.NetworkPackage.{Reader, Writer}
  alias TejenteWeb.{Composition, NetworkImports}
  alias TejenteWeb.Test.AuthHelpers

  @endpoint TejenteWeb.Endpoint

  setup_all do
    real_connections()
    takes_exports()
    use_disk_vault()
    server = start_server()

    workspace = Path.join(System.tmp_dir!(), "hostile-test-#{System.unique_integer([:positive])}")
    Application.put_env(:tejente_knowledge, :export_dir, workspace)

    on_exit(fn ->
      Application.delete_env(:tejente_knowledge, :export_dir)
      File.rm_rf!(workspace)
    end)

    %{package: source_package(server.port)}
  end

  setup do
    instance = AuthHelpers.create_user(["instance_admin"])
    %{instance: instance, copy: "bad-#{System.unique_integer([:positive])}"}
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

  defp req, do: unique("r")

  defp source_package(port) do
    network = create_network(unique("hsrc"))
    admin = AuthHelpers.create_user()
    add_member(network, admin, "boss", ["role:partner"], true)
    token = member(network, "writer", :person, ["role:partner"], nil, true)

    %{error?: false} =
      call(port, token, network, "custody", %{
        "action" => "deposit",
        "requestId" => req(),
        "area" => "projects",
        "title" => "plan.md",
        "name" => "plan.md",
        "text" => "a very private plan of the house"
      })

    d = Composition.scheduled_deps(network)
    phase = &%{name: &1, responsible: %{person: "boss"}, closes: "c", work_title: "#{&1} {case}"}

    {:ok, created} =
      Propose.run(d, "boss", %{
        request_id: req(),
        area: "projects",
        name: "Delivery",
        phases: [phase.("plan")]
      })

    {:ok, _} =
      Decide.run(d, "boss", %{request_id: req(), ids: [created.version_id], action: :approve})

    {:ok, _} = Start.run(d, "boss", %{request_id: req(), area: "projects", name: "Acme"})

    d = Composition.scheduled_deps(network)
    {:ok, %{id: id}} = Request.run(d, admin.actor)
    :ok = Prepare.run(d, id)
    {:ok, exports} = Status.run(d, admin.actor)
    assert %{state: :ready} = Enum.find(exports, &(&1.id == id))
    conn = init_test_session(build_conn(), %{"user_token" => admin.token})
    conn = get(conn, "/n/#{network}/exports/#{id}/download")
    assert conn.status == 200
    conn.resp_body
  end

  defp temp(name) do
    path = Path.join(System.tmp_dir!(), "#{name}-#{System.unique_integer([:positive])}.zip")
    on_exit(fn -> File.rm(path) end)
    path
  end

  # the package written again, each collection through `change`
  defp tampered(bytes, change) do
    source = temp("hostile-in")
    File.write!(source, bytes)
    names = EctoPackageRows.collections() ++ ReadPackageRows.collections()
    {:ok, package} = Reader.open(source, collections: names)
    manifest = package.manifest
    target = temp("hostile-out")

    {:ok, writer} =
      Writer.create(target,
        network: manifest.network,
        tejente_version: manifest.tejente_version,
        created_at: manifest.created_at
      )

    writer =
      Enum.reduce(Map.keys(manifest.collections), writer, fn name, writer ->
        {:ok, lines} = Reader.reduce_collection(package, name, [], &[&1 | &2])
        {:ok, writer} = Writer.collection(writer, name, change.(name, Enum.reverse(lines)))
        writer
      end)

    writer =
      for "files/" <> sha <- Map.keys(manifest.entries), reduce: writer do
        writer ->
          {:ok, content} = Reader.reduce_file(package, sha, "", &(&2 <> &1))
          {:ok, writer} = Writer.file(writer, sha, [content])
          writer
      end

    {:ok, _} = Writer.close(writer)
    Reader.close(package)
    File.read!(target)
  end

  defp import!(actor, bytes, copy) do
    {:ok, job} = NetworkImports.start(actor, %{request_id: req(), size: byte_size(bytes)})

    for number <- 1..NetworkImport.parts(job) do
      offset = (number - 1) * NetworkImport.part_size()
      size = NetworkImport.part_size(job, number)
      :ok = NetworkImports.put_part(actor, job.id, number, binary_part(bytes, offset, size))
    end

    email = "hostile-#{System.unique_integer([:positive])}@example.com"
    {:ok, _} = NetworkImports.submit(actor, job.id, %{email: email, network_id: copy})
    run()
    {:ok, %{import: job}} = NetworkImports.status(actor, job.id)
    job
  end

  defp run do
    case NetworkImports.run_once() do
      :idle -> :ok
      _ -> run()
    end
  end

  # every table with the column, with rows of `network` in it
  defp left(network) do
    %{rows: tables} =
      Repo.query!("""
      SELECT format('%I.%I', table_schema, table_name) FROM information_schema.columns
      WHERE table_schema IN ('knowledge', 'networks') AND column_name = 'network_id'
        AND table_name <> 'network_imports'
      """)

    for [table] <- tables,
        [[n]] = Repo.query!("SELECT count(*) FROM #{table} WHERE network_id = $1", [network]).rows,
        n > 0,
        do: table
  end

  defp source_id(bytes) do
    opened = TejenteWeb.Test.ImportHelpers.opened!(bytes)
    [%{"id" => id}] = TejenteWeb.Test.ImportHelpers.lines(opened, "networks.networks")
    id
  end

  # the first line of `collection` through `change`
  defp first(collection, change) do
    fn
      ^collection, [line | rest] -> [change.(line) | rest]
      _, lines -> lines
    end
  end

  defp refused(instance, package, copy, change) do
    job = import!(instance.actor, tampered(package, change), copy)
    assert {job.state, job.failure} == {:failed, "invalid_package"}, inspect(job.detail)
    assert left(copy) == []
    job.detail
  end

  # -- the cases -------------------------------------------------------------------------------

  test "NI3 the package written again without a change imports",
       %{instance: instance, package: package, copy: copy} do
    job = import!(instance.actor, tampered(package, fn _, lines -> lines end), copy)
    assert {job.state, job.failure, job.detail} == {:done, nil, nil}
  end

  test "NI3 a row that names another network is refused",
       %{instance: instance, package: package, copy: copy} do
    for collection <- ["knowledge.cases", "networks.memberships", "knowledge.documents"] do
      change = first(collection, &Map.put(&1, "network_id", "acme"))
      assert refused(instance, package, copy, change) =~ "another network"
    end
  end

  test "NI3 a column Tejente does not have is refused",
       %{instance: instance, package: package, copy: copy} do
    for collection <- ["knowledge.documents", "networks.roles", "networks.memberships"],
        column <- ["user_id", "x\"); DROP TABLE knowledge.claims; --"] do
      change = first(collection, &Map.put(&1, column, "x"))
      assert refused(instance, package, copy, change)
    end
  end

  test "NI3 a reference to what the package has not is refused",
       %{instance: instance, package: package, copy: copy} do
    change = fn
      "knowledge.cases", _ -> []
      _, lines -> lines
    end

    assert refused(instance, package, copy, change) =~ "which the package has not"
  end

  test "NI17 a content the package has not is refused without naming it",
       %{instance: instance, package: package, copy: copy} do
    other = "vault_" <> String.duplicate("a", 64)

    change = fn
      "knowledge.documents", lines ->
        for line <- lines do
          json = Regex.replace(~r/vault_[0-9a-f]{64}/, JSON.encode!(line), other)
          JSON.decode!(json)
        end

      _, lines ->
        lines
    end

    detail = refused(instance, package, copy, change)
    assert detail =~ "the package has not"
    refute detail =~ "vault_"
  end

  test "NI4 a stored value that names an atom or a struct Tejente does not write is refused",
       %{instance: instance, package: package, copy: copy} do
    atom = "zz_never_seen_#{System.unique_integer([:positive])}"

    for value <- [
          %{"$a" => atom},
          %{"$s" => "Elixir.File.Stream", "f" => %{}},
          %{"$m" => [[%{"$a" => atom}, 1]]}
        ] do
      change =
        first("knowledge.cases", fn line ->
          update_in(line, ["data", "f"], &Map.put(&1, "name", value))
        end)

      assert refused(instance, package, copy, change)
    end

    assert_raise ArgumentError, fn -> String.to_existing_atom(atom) end
  end

  test "NI4 a state that is not one is refused",
       %{instance: instance, package: package, copy: copy} do
    change =
      first("knowledge.work_items", &put_in(&1, ["data", "f", "state"], %{"$a" => "system"}))

    assert refused(instance, package, copy, change)
  end

  test "NI4 a member who would pass for Tejente or the instance is refused",
       %{instance: instance, package: package, copy: copy} do
    for {field, value} <- [
          {"actor_id", "system"},
          {"actor_id", "instance-admin"},
          {"roles", ["instance_admin"]},
          {"admin", "yes"},
          {"name", "<script>alert(1)</script>\n"}
        ] do
      change = first("networks.memberships", &Map.put(&1, field, value))
      assert refused(instance, package, copy, change), "#{field} #{inspect(value)}"
    end
  end

  test "NI4 a content that is not what its hash says is refused",
       %{instance: instance, package: package, copy: copy} do
    change = fn
      "knowledge.files", lines ->
        Enum.map(lines, &Map.put(&1, "sha256", String.duplicate("a", 64)))

      _, lines ->
        lines
    end

    assert refused(instance, package, copy, change)
  end

  test "NI3 a value of another type is refused",
       %{instance: instance, package: package, copy: copy} do
    change = first("networks.networks", &Map.put(&1, "inserted_at", "not a date"))
    assert refused(instance, package, copy, change)
  end

  test "NI4 a value of a column, or of a list of a document, that no code writes is refused",
       %{instance: instance, package: package, copy: copy} do
    atom = "zz_never_seen_#{System.unique_integer([:positive])}"

    for {collection, change} <- [
          {"knowledge.cases", &Map.put(&1, "state", atom)},
          {"knowledge.workflows", &Map.put(&1, "state", atom)},
          {"knowledge.work_items", &put_in(&1, ["data", "f", "assignees"], ["boss"])},
          {"knowledge.workflow_versions", &put_in(&1, ["data", "f", "phases"], ["plan"])},
          {"networks.memberships", &Map.put(&1, "kind", atom)}
        ] do
      assert refused(instance, package, copy, first(collection, change)), collection
    end

    assert_raise ArgumentError, fn -> String.to_existing_atom(atom) end
  end

  test "NI4 an edge whose type is not one is refused",
       %{instance: instance, package: package, copy: copy} do
    source = source_id(package)
    atom = "zz_never_seen_#{System.unique_integer([:positive])}"

    change = fn
      "knowledge.edges", lines ->
        [%{"network_id" => source, "from_node" => "a", "to_node" => "b", "type" => atom} | lines]

      _, lines ->
        lines
    end

    assert refused(instance, package, copy, change) =~ "the type of a row of knowledge.edges"
    assert_raise ArgumentError, fn -> String.to_existing_atom(atom) end
  end

  test "NI4 a document of the administration of another shape is refused",
       %{instance: instance, package: package, copy: copy} do
    source = source_id(package)

    for {collection, line, why} <- [
          {"networks.admin_log",
           %{"event" => "member.added", "detail" => "text", "by" => "boss", "on" => "writer"},
           "a detail of the log is not one"},
          {"networks.role_history",
           %{
             "role_id" => "role:partner",
             "actor_id" => "boss",
             "action" => "created",
             "changes" => [1]
           }, "a change of a role is not one"}
        ] do
      line =
        Map.merge(line, %{"network_id" => source, "at" => "2027-01-01T00:00:00"})

      change = fn
        ^collection, lines -> [line | lines]
        _, lines -> lines
      end

      assert refused(instance, package, copy, change) == why
    end
  end

  test "NI4 an address of an external system that is not one is refused",
       %{instance: instance, package: package, copy: copy} do
    source = source_id(package)

    for address <- ["javascript:alert(1)", "file:///etc/passwd"] do
      change = fn
        "knowledge.external_systems", _ ->
          [
            %{
              "network_id" => source,
              "id" => "sys_1",
              "name" => "crm",
              "address" => address,
              "created_by" => "boss",
              "created_at" => "2027-01-01T00:00:00",
              "disabled" => false
            }
          ]

        _, lines ->
          lines
      end

      assert refused(instance, package, copy, change) =~ "an address that is not one"
    end
  end
end
