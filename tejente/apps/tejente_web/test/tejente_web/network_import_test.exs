defmodule TejenteWeb.NetworkImportTest do
  # The import of a whole network (SPRINT-181, ADR-158), on Postgres and the disk vault, through the adapters the
  # application runs with. The package is the one the export of SPRINT-180 makes. Real connections, and it
  # changes the environment of the node.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import TejenteWeb.Test.McpHelpers
  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Knowledge.Cases.Application.{Get, Start}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Exports.Application.{Prepare, Request, Status}
  alias Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows
  alias Tejente.Knowledge.ExternalSystems.Application.{ConfirmPin, Deliver, RequestPin}
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Follows.Application.{SendMails, Subscribe}
  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Work.Application.{Close, Create, Update}
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias Tejente.Networks.Memberships.Application.AcceptInvitation
  alias Tejente.Networks.Networks.Application.ReadPackageRows
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias Tejente.Shared.NetworkPackage.Reader
  alias TejenteWeb.{Composition, Directory, NetworkImports}
  alias TejenteWeb.Test.{AuthHelpers, NoLeakWorld, RecordingSender}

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

  # the lines of a collection as two packages of two networks can be compared
  defp comparable(package, name, network) do
    package
    |> lines(name)
    |> Enum.map(fn line ->
      line
      # who has not joined since the import is marked in the copy of the copy
      |> Map.drop(["network_id", "waiting"])
      |> JSON.encode!()
      |> String.replace(network, "NETWORK")
      |> JSON.decode!()
    end)
    |> Enum.sort()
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
         %{job: job, copy: copy, package: package, auditor: auditor, source: source} do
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

      different =
        for name <- EctoPackageRows.collections() ++ ReadPackageRows.collections(),
            # what the ADR lists: the instance writes its own log of the invitation
            name not in ["networks.networks", "networks.admin_log"],
            same = comparable(original, name, source),
            other = comparable(again, name, copy) |> Enum.reject(&(&1["actor_id"] == member)),
            same != other,
            do: {name, Enum.take(same -- other, 2), Enum.take(other -- same, 2)}

      assert different == []

      kept = ~w(inserted_at onboarding_ended_at)
      [was] = lines(original, "networks.networks")
      [is] = lines(again, "networks.networks")
      assert Map.take(is, kept) == Map.take(was, kept)

      # the history of the administration is all there, before what this instance added
      log = &Enum.map(lines(&1, "networks.admin_log"), fn line -> line["at"] end)
      assert List.starts_with?(log.(again), log.(original))
    end

    test "NI12 search answers by words and by meaning once indexed, and says while it is not",
         %{copy: copy, source: source, package: package} do
      d = Composition.scheduled_deps(copy)
      found = fn d, query -> Search.run(d, "boss", %{question: query}) end
      [%{"data" => %{"f" => %{"text" => text}}} | _] = lines(opened!(package), "knowledge.claims")

      {:ok, %{results: [_ | _]} = answer} = found.(d, text)
      refute Map.has_key?(answer, :indexing)

      for table <- ~w(knowledge.vector_index knowledge.lexical_index) do
        assert count(table, copy) > 0
        assert count(table, copy) <= count(table, source)
      end

      :ok = d.import_data.set_indexing(d.scope, "meaning")
      assert {:ok, %{indexing: "meaning"}} = found.(d, text)
      :ok = d.import_data.set_indexing(d.scope, nil)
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

  # -- external systems and follows -------------------------------------------------------

  defp req, do: unique("r")

  defp at_system_phase do
    network =
      create_network(unique("ext"), [
        %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
      ])

    marta = AuthHelpers.create_user()
    add_member(network, marta, "marta", ["role:partner"], true)
    add_member(network, AuthHelpers.create_user(), "pedro", ["role:partner"])
    d = Composition.scheduled_deps(network)

    system = %ExternalSystem{
      id: "extsys_a",
      name: "Builder",
      created_by: "marta",
      created_at: DateTime.utc_now(),
      confirmed: %Endpoint{
        url: "https://builder.example.com/hook",
        secret: "whsec_" <> Base.encode64(String.duplicate("k", 32)),
        areas: :all
      }
    }

    :ok = d.uow.in_areas(d.scope, [], &d.external_systems.insert(&1, system))
    phase = &%{name: &1, responsible: &2, closes: "c", work_title: "#{&1} {case}"}

    {:ok, created} =
      Propose.run(d, "marta", %{
        request_id: req(),
        area: "projects",
        name: "Delivery",
        phases: [
          Map.put(phase.("plan", %{person: "marta"}), :next, "build"),
          phase.("build", %{system: "extsys_a"})
        ]
      })

    {:ok, _} =
      Decide.run(d, "marta", %{request_id: req(), ids: [created.version_id], action: :approve})

    for who <- ~w(marta pedro) do
      {:ok, _} =
        Subscribe.run(d, who, %{
          request_id: req(),
          area: "projects",
          events: [%{event: "case.advanced", title: "#{who} saw it move"}]
        })
    end

    {:ok, started} = Start.run(d, "marta", %{request_id: req(), area: "projects", name: "Acme"})
    cmd = %{request_id: req(), id: started.work_id, outcome: :done, reason: "Planned."}
    {:ok, %{case: %{next_work_id: work_id}}} = Close.run(d, "marta", cmd)

    %{network: network, marta: marta, case_id: started.case_id, work_id: work_id}
  end

  describe "an imported workflow with an external system" do
    setup do
      RecordingSender.use_in_test()
      source = at_system_phase()
      package = package_of(source.network, source.marta)
      instance = AuthHelpers.create_user(["instance_admin"])
      copy = "ext-copy-#{System.unique_integer([:positive])}"

      job =
        import!(instance.actor, package, %{network_id: copy, email: source.marta.email})

      assert {job.state, job.failure, job.detail} == {:done, nil, nil}
      Map.merge(source, %{copy: copy, job: job})
    end

    test "NI13 nothing is sent before the PIN and the test, and then the open phase goes on",
         %{copy: copy, marta: marta, case_id: case_id, work_id: work_id, job: job} do
      assert job.administrator == "marta"
      d = Composition.scheduled_deps(copy)
      {:ok, _} = Deliver.run(d)
      refute_receive {:external_message, _}, 100

      {:ok, found} = Get.run(d, "marta", %{id: case_id})
      assert %{system: %{waits_confirmation: true}} = List.last(found.steps)

      # the administrator joins and confirms the system
      "/invitations/" <> token = invitation_path(job)

      assert {:ok, _} =
               AcceptInvitation.run(%{token: token, user_id: marta.id, email: marta.email})

      # NI10: who was a member keeps their actor, their works and their authorship
      d = Composition.scheduled_deps(copy)
      {:ok, joined} = Get.run(d, "marta", %{id: case_id})
      assert [%{closed_by: "marta"}, _] = joined.steps
      assert count("networks.memberships", copy) == 1

      cmd = %{id: "extsys_a", ip: unique("ip"), mail?: true}
      assert {:ok, %{delivery: %{pin: pin}}} = RequestPin.run(d, marta.actor, cmd)
      refute_receive {:external_message, _}, 100

      assert {:ok, %{outcome: %{result: :ok}}} =
               ConfirmPin.run(d, marta.actor, %{id: "extsys_a", pin: pin})

      assert_receive {:external_message, test}
      assert %{"type" => "test"} = JSON.decode!(test.body)

      {:ok, _} = Deliver.run(Composition.scheduled_deps(copy))
      assert_receive {:external_message, notice}
      assert notice.secret != "whsec_" <> Base.encode64(String.duplicate("k", 32))
      assert %{"actions" => %{"work_id" => ^work_id}} = JSON.decode!(notice.body)
      refute_receive {:external_message, _}, 100
    end

    test "NI12 the follow of who joined sends its mail with its title; who waits is sent nothing",
         %{copy: copy, marta: marta, job: job} do
      # before there is mail: with it the link is only in the mail
      "/invitations/" <> token = invitation_path(job)
      restore_mail()
      instance_mail()

      assert Repo.query!(
               "SELECT recipient FROM knowledge.workflow_follows WHERE network_id = $1 ORDER BY 1",
               [copy]
             ).rows == [["marta"], ["pedro"]]

      d = Composition.scheduled_deps(copy)
      assert {:ok, %{sent: 0}} = SendMails.run(d)

      accept = %{token: token, user_id: marta.id, email: marta.email}
      assert {:ok, _} = AcceptInvitation.run(accept)

      # of what happened before joining, nothing; then an event of now
      d = Composition.scheduled_deps(copy)
      assert {:ok, %{sent: 0}} = SendMails.run(d)
      {:ok, started} = Start.run(d, "marta", %{request_id: req(), area: "projects", name: "Zeta"})
      cmd = %{request_id: req(), id: started.work_id, outcome: :done, reason: "Planned."}
      {:ok, _} = Close.run(d, "marta", cmd)

      flush_mail()
      assert {:ok, %{sent: 1}} = SendMails.run(Composition.scheduled_deps(copy))
      assert_receive {:instance_mail, body}
      assert body["to"] == [marta.email] or body["to"] == marta.email
      assert body["subject"] =~ "marta saw it move"
      refute_receive {:instance_mail, _}, 100

      # the follow of who waits is still there (WF46 ends those of who left)
      assert count("knowledge.workflow_follows", copy) == 2
    end
  end

  defp flush_mail do
    receive do
      {:instance_mail, _} -> flush_mail()
    after
      0 -> :ok
    end
  end

  # the link of the administrator, as the instance account gets it where no mail goes out
  defp invitation_path(job) do
    instance = AuthHelpers.create_user(["instance_admin"])
    {:ok, %{link: link}} = NetworkImports.invite_administrator(instance.actor, job.id)
    URI.parse(link).path
  end

  defmodule NoModel do
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.Embedder

    @impl true
    def model(_scope), do: "hashing-64"

    @impl true
    def embed(_scope, _texts, _input), do: {:error, :unavailable}
  end

  test "NI7 a work an agent took for its role is open again, with nobody on it",
       %{instance: instance, port: port} do
    # an area an agent sees
    open = %{"level" => "open", "defaultVisibility" => "public"}
    areas = [%{"id" => "projects", "owner" => "role:partner", "policy" => open}]
    network = create_network(unique("agent-role"), areas)
    admin = AuthHelpers.create_user()
    add_member(network, admin, "boss", ["role:partner"], true)
    token = member(network, "bot", :agent, ["role:partner"], nil, true)
    d = Composition.scheduled_deps(network)

    # the work of a phase of a role is born for it, with nobody on it
    phase = %{
      name: "check",
      responsible: %{role: "role:partner"},
      closes: "c",
      work_title: "Check {case}"
    }

    {:ok, created} =
      Propose.run(d, "boss", %{
        request_id: unique("flow"),
        area: "projects",
        name: "Roof",
        phases: [phase]
      })

    approve = %{request_id: unique("ok"), ids: [created.version_id], action: :approve}
    {:ok, _} = Decide.run(d, "boss", approve)
    case_of = %{request_id: unique("case"), area: "projects", name: "Acme"}
    {:ok, %{work_id: work_id}} = Start.run(d, "boss", case_of)
    d = Composition.scheduled_deps(network)

    %{error?: false} =
      call(port, token, network, "work", %{
        "action" => "update",
        "requestId" => unique("take"),
        "id" => work_id,
        "state" => "in_progress"
      })

    held = d.work.get(d.scope, work_id)
    assert [%{id: "bot", via_role: true}] = held.assignees

    bytes = package_of(network, admin)
    copy = unique("released")
    assert import!(instance.actor, bytes, %{network_id: copy}).state == :done

    d = Composition.scheduled_deps(copy)
    work = d.work.get(d.scope, work_id)
    assert {work.assignees, work.claim, work.state, work.role} == {[], nil, :open, "role:partner"}
  end

  test "NI7 a pending import of documents fails and a work held by an agent is released",
       %{instance: instance} do
    network = create_network(unique("running"))
    admin = AuthHelpers.create_user()
    add_member(network, admin, "boss", ["role:partner"], true)
    d = Composition.scheduled_deps(network)

    file = %{content: "# The roof\n", name: "roof.md", media_type: "text/markdown"}

    {:ok, %{status: :queued, job_id: job_id}} =
      Ingest.run(d, "boss", %{
        request_id: unique("ing"),
        area: "projects",
        source: %{location: "roof.md", file: file, official: false},
        mode: :once,
        document_state: :approved
      })

    {:ok, %{work_id: work_id}} =
      Create.run(d, "boss", %{
        request_id: unique("work"),
        area: "projects",
        title: "Check the roof",
        assignees: ["boss"]
      })

    key = %{key: "muse", key_id: "key-1"}
    cmd = %{request_id: unique("take"), id: work_id, state: :in_progress}
    {:ok, _} = Update.run(d, "boss", cmd, key)
    assert d.work.get(d.scope, work_id).claim

    bytes = package_of(network, admin)
    copy = unique("stopped")
    job = import!(instance.actor, bytes, %{network_id: copy})
    assert job.state == :done

    d = Composition.scheduled_deps(copy)
    assert d.work.get(d.scope, work_id).claim == nil

    assert Repo.query!(
             "SELECT status FROM knowledge.import_jobs WHERE network_id = $1 AND id = $2",
             [
               copy,
               job_id
             ]
           ).rows == [["failed"]]
  end

  test "NI12 with no model the network works and its words are indexed",
       %{package: package} do
    instance = AuthHelpers.create_user(["instance_admin"])
    previous = Application.get_env(:tejente_web, Composition, [])
    Application.put_env(:tejente_web, Composition, Keyword.put(previous, :embedder, NoModel))
    on_exit(fn -> Application.put_env(:tejente_web, Composition, previous) end)

    copy = "nomodel-#{System.unique_integer([:positive])}"
    job = import!(instance.actor, package, %{network_id: copy})

    assert {job.state, job.detail} == {:done, "no_model"}
    assert count("knowledge.lexical_index", copy) > 0
    assert count("knowledge.vector_index", copy) == 0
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
