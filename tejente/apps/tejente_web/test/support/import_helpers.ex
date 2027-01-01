defmodule TejenteWeb.Test.ImportHelpers do
  @moduledoc "What the tests of the import of a network share: a source network, its package and what is left."
  import ExUnit.Assertions
  import Phoenix.ConnTest
  import Plug.Conn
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

  defp req, do: unique("r")

  @doc "Lets the instance export, and sets a folder of work; both back when the test ends."
  def exports!(context) do
    previous = Application.get_env(:tejente_web, Composition, [])
    Application.put_env(:tejente_web, Composition, Keyword.put(previous, :exports_off, false))
    workspace = Path.join(System.tmp_dir!(), "#{context}-#{System.unique_integer([:positive])}")
    Application.put_env(:tejente_knowledge, :export_dir, workspace)

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:tejente_web, Composition, previous)
      Application.delete_env(:tejente_knowledge, :export_dir)
      File.rm_rf!(workspace)
    end)
  end

  @doc "A network with an administrator, a document, a workflow and a case, and what else `more` adds."
  def source_network(port, more \\ fn _network -> :ok end) do
    network = create_network(unique("src"))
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
        phases: [Map.put(phase.("plan"), :next, "ship"), phase.("ship")]
      })

    {:ok, _} =
      Decide.run(d, "boss", %{request_id: req(), ids: [created.version_id], action: :approve})

    {:ok, started} = Start.run(d, "boss", %{request_id: req(), area: "projects", name: "Acme"})
    more.(network)

    %{
      network: network,
      admin: admin,
      token: token,
      work_id: started.work_id,
      package: package_of(network, admin)
    }
  end

  def package_of(network, user) do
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

  def upload(actor, bytes) do
    {:ok, job} = NetworkImports.start(actor, %{request_id: req(), size: byte_size(bytes)})

    for number <- 1..NetworkImport.parts(job) do
      offset = (number - 1) * NetworkImport.part_size()
      size = NetworkImport.part_size(job, number)
      :ok = NetworkImports.put_part(actor, job.id, number, binary_part(bytes, offset, size))
    end

    job
  end

  def email, do: "imp-#{System.unique_integer([:positive])}@example.com"

  def queued(actor, bytes, copy) do
    job = upload(actor, bytes)
    {:ok, job} = NetworkImports.submit(actor, job.id, %{email: email(), network_id: copy})
    job
  end

  def run(opts \\ []) do
    case NetworkImports.run_once(opts) do
      :idle -> :ok
      _ -> run(opts)
    end
  end

  def job!(actor, job) do
    {:ok, %{import: job}} = NetworkImports.status(actor, job.id)
    job
  end

  def rows(sql, params \\ []), do: Repo.query!(sql, params).rows

  # every table of the schema that has the column, with the rows of `network` in it
  def left(network) do
    tables =
      rows("""
      SELECT format('%I.%I', table_schema, table_name) FROM information_schema.columns
      WHERE table_schema IN ('knowledge', 'networks') AND column_name = 'network_id'
        AND table_name <> 'network_imports'
      """)

    for [table] <- tables,
        [[n]] = rows("SELECT count(*) FROM #{table} WHERE network_id = $1", [network]),
        n > 0,
        do: {table, n}
  end

  def files(vault, network),
    do:
      Path.wildcard(Path.join([vault, network, "**"]), match_dot: true)
      |> Enum.filter(&File.regular?/1)

  def expire_leases,
    do: rows("UPDATE networks.network_imports SET lease_until = now() - interval '1 hour'")

  def assert_nothing_left(copy, vault) do
    assert left(copy) == []
    assert files(vault, copy) == []
    assert rows("SELECT id FROM networks.networks WHERE id = $1", [copy]) == []
  end

  # -- packages ------------------------------------------------------------------------------

  defp temp(name) do
    path = Path.join(System.tmp_dir!(), "#{name}-#{System.unique_integer([:positive])}.zip")
    ExUnit.Callbacks.on_exit(fn -> File.rm(path) end)
    path
  end

  defp names, do: EctoPackageRows.collections() ++ ReadPackageRows.collections()

  def opened!(bytes) do
    path = temp("opened")
    File.write!(path, bytes)
    {:ok, package} = Reader.open(path, collections: names())
    assert Reader.verify(package) == :ok
    package
  end

  def lines(package, name) do
    {:ok, read} = Reader.reduce_collection(package, name, [], &[&1 | &2])
    Enum.reverse(read)
  end

  # the lines of a collection as two packages of two networks can be compared
  def comparable(package, name, network) do
    package
    |> lines(name)
    |> Enum.map(fn line ->
      line
      # who has not joined since an import is marked; the copy of a copy marks everybody
      |> Map.drop(["network_id", "waiting"])
      |> JSON.encode!()
      |> String.replace(network, "NETWORK")
      |> JSON.decode!()
    end)
    |> Enum.sort()
  end

  @doc """
  The collections that differ between a package and that of its copy, but what ADR-158 lists: the row of the
  network, the admin log, where the instance writes what it does, and the member `added` to export the copy.
  """
  def differences(original, source, again, copy, added) do
    for name <- names(),
        name not in ["networks.networks", "networks.admin_log"],
        was = comparable(original, name, source),
        is =
          again
          |> comparable(name, copy)
          |> Enum.reject(&(&1["actor_id"] == added)),
        was != is,
        do: {name, Enum.take(was -- is, 2), Enum.take(is -- was, 2)}
  end

  @doc "The package written again, each collection through `change`."
  def tampered(bytes, change) do
    package = opened!(bytes)
    manifest = package.manifest
    target = temp("tampered")

    {:ok, writer} =
      Writer.create(target,
        network: manifest.network,
        tejente_version: manifest.tejente_version,
        created_at: manifest.created_at
      )

    writer =
      Enum.reduce(Map.keys(manifest.collections), writer, fn name, writer ->
        {:ok, writer} = Writer.collection(writer, name, change.(name, lines(package, name)))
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

  @doc "`change` on the first line of `collection`."
  def first(collection, change) do
    fn
      ^collection, [line | rest] -> [change.(line) | rest]
      _, lines -> lines
    end
  end

  def bearer(conn, token), do: put_req_header(conn, "authorization", "Bearer " <> token)
end
