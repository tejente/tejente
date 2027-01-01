defmodule TejenteWeb.NetworkImportDoorsTest do
  # While a network is imported it does not exist (NI2), and what fails leaves nothing of it (NI7, NI9).
  # SPRINT-181, ADR-158. On Postgres and the disk vault; real connections.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import TejenteWeb.Test.McpHelpers
  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias Tejente.Knowledge.Cases.Application.{Get, Start}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Exports.Application.{Prepare, Request, Status}
  alias Tejente.Knowledge.Infrastructure.PendingTrays
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Work.Application.Close
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias Tejente.Networks.Memberships.Application.CreateInvitation
  alias Tejente.Networks.Networks.Application.ListNetworks
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, NetworkImports}
  alias TejenteWeb.Test.AuthHelpers

  @endpoint TejenteWeb.Endpoint

  setup_all do
    real_connections()
    takes_exports()
    vault = use_disk_vault()
    server = start_server()

    workspace = Path.join(System.tmp_dir!(), "doors-test-#{System.unique_integer([:positive])}")
    Application.put_env(:tejente_knowledge, :export_dir, workspace)

    on_exit(fn ->
      Application.delete_env(:tejente_knowledge, :export_dir)
      File.rm_rf!(workspace)
    end)

    source = source_network(server.port)
    %{port: server.port, vault: vault, source: source, workspace: workspace}
  end

  setup do
    instance = AuthHelpers.create_user(["instance_admin"])
    %{instance: instance, copy: "door-#{System.unique_integer([:positive])}"}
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

  # a network with a case open, a document and an administrator, and its package
  defp source_network(port) do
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

    %{
      network: network,
      admin: admin,
      token: token,
      case_id: started.case_id,
      work_id: started.work_id,
      package: package_of(network, admin)
    }
  end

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

  defp queued(actor, bytes, copy) do
    {:ok, job} = NetworkImports.start(actor, %{request_id: req(), size: byte_size(bytes)})

    for number <- 1..NetworkImport.parts(job) do
      offset = (number - 1) * NetworkImport.part_size()
      size = NetworkImport.part_size(job, number)
      :ok = NetworkImports.put_part(actor, job.id, number, binary_part(bytes, offset, size))
    end

    email = "doors-#{System.unique_integer([:positive])}@example.com"
    {:ok, job} = NetworkImports.submit(actor, job.id, %{email: email, network_id: copy})
    job
  end

  defp run(opts \\ []) do
    case NetworkImports.run_once(opts) do
      :idle -> :ok
      _ -> run(opts)
    end
  end

  defp job!(actor, job) do
    {:ok, %{import: job}} = NetworkImports.status(actor, job.id)
    job
  end

  # every table of the schema that has the column, with the rows of `network` in it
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
        do: {table, n}
  end

  defp files(vault, network),
    do:
      Path.wildcard(Path.join([vault, network, "**"]), match_dot: true)
      |> Enum.filter(&File.regular?/1)

  defp rows(sql, params), do: Repo.query!(sql, params).rows

  defp expire_leases,
    do: Repo.query!("UPDATE networks.network_imports SET lease_until = now() - interval '1 hour'")

  defp assert_nothing_left(copy, vault) do
    assert left(copy) == []
    assert files(vault, copy) == []
    assert rows("SELECT id FROM networks.networks WHERE id = $1", [copy]) == []
  end

  # -- the doors -------------------------------------------------------------------------------

  # what each door answers while the content of the network is already there
  defp probe(:web, copy, source) do
    conn = init_test_session(build_conn(), %{"user_token" => source.admin.token})
    get(conn, "/n/#{copy}").status
  end

  defp probe(:mcp, copy, source) do
    %{status: status} =
      build_conn()
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> source.token)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> post("/n/#{copy}/mcp", "{}")

    status
  end

  defp probe(:api_key, copy, source) do
    CreateApiKey.run(%{
      id: Ecto.UUID.generate(),
      name: "agent",
      permissions: ["knowledge.claim.search"],
      network: copy,
      admin_of: nil,
      actor: source.admin.actor
    })
  end

  defp probe(:knowledge, copy, _source) do
    d = composed(copy)
    {d.network_status.status(d.scope), copy in d.network_status.active_networks(d.scope)}
  end

  defp probe(:config, copy, _source) do
    Composition.load_config(copy)
  end

  defp probe(:invitations, copy, _source) do
    CreateInvitation.run(%{
      actor: Actor.system(),
      network: copy,
      email: "x@example.com",
      actor_id: "intruder",
      kind: :person,
      roles: [],
      admin: true
    })
  end

  defp probe(:listed, copy, _source) do
    {:ok, networks} = ListNetworks.run(%{actor: Actor.system()})
    Enum.any?(List.wrap(networks), &(inspect(&1) =~ copy))
  end

  defp probe(:rows, copy, _source) do
    rows("SELECT status FROM networks.networks WHERE id = $1", [copy])
  end

  defp probe(:events, copy, _source) do
    rows(
      "SELECT (SELECT count(*) FROM knowledge.domain_events WHERE payload::text LIKE $1) + " <>
        "(SELECT count(*) FROM knowledge.notice_outbox WHERE network_id = $2)",
      ["%#{copy}%", copy]
    )
  end

  defp composed(network),
    do: Composition.deps(network, %Tejente.Knowledge.Shared.Domain.NetworkConfig{})

  describe "while it imports" do
    setup %{instance: instance, copy: copy, source: source} do
      restore_mail()
      instance_mail()
      job = queued(instance.actor, source.package, copy)
      test = self()

      doors = [
        :web,
        :mcp,
        :api_key,
        :knowledge,
        :config,
        :invitations,
        :listed,
        :rows,
        :events
      ]

      run(
        step: fn
          # the claims and documents are written by then
          "knowledge.files" ->
            for door <- doors, do: send(test, {door, probe(door, copy, source)})
            send(test, {:mails, Process.info(self(), :messages)})
            send(test, {:written, left(copy)})

          _ ->
            :ok
        end
      )

      assert job!(instance.actor, job).state == :done
      %{job: job}
    end

    test "NI2 the web answers as for no network" do
      assert_received {:written, [_ | _]}
      assert_received {:web, status}
      assert status in [302, 403, 404]
    end

    test "NI2 MCP answers as for no network" do
      assert_received {:mcp, status}
      assert status in [401, 403, 404]
    end

    test "NI2 no key is made for it", %{copy: copy} do
      assert_received {:api_key, {:error, _}}
      assert rows("SELECT 1 FROM accounts.api_keys WHERE network_id = $1", [copy]) == []
    end

    test "NI2 knowledge, and so search, neither reads nor writes it, and no scheduler runs it" do
      assert_received {:knowledge, {:importing, false}}
      assert_received {:config, {:error, _}}
    end

    test "NI2 nobody is invited to it and it is not listed" do
      assert_received {:invitations, {:error, _}}
      assert_received {:listed, false}
    end

    test "NI2 no event, notice or mail leaves while it is written, and the previous release sees it deleted" do
      assert_received {:events, [[0]]}
      assert_received {:rows, [["deleted"]]}
      assert_received {:mails, {:messages, messages}}
      refute Enum.any?(messages, &match?({:instance_mail, _}, &1))
    end

    test "NI11 once active there is one network skill and no mail but the invitation",
         %{copy: copy} do
      assert_received {:instance_mail, invitation}
      assert inspect(invitation) =~ "/invitations/"
      refute_received {:instance_mail, _}

      # what the creation event asks, as the bus does it; twice, as at least once means
      event = struct(Tejente.NetworksContracts.NetworkCreated, network_id: copy)

      network_skills = fn ->
        rows("SELECT id FROM knowledge.skills WHERE network_id = $1", [copy])
      end

      :ok = TejenteWeb.NetworkSkillSubscriber.handle(event)
      after_once = network_skills.()
      :ok = TejenteWeb.NetworkSkillSubscriber.handle(event)
      assert network_skills.() == after_once
      assert length(after_once) == 1
    end
  end

  # -- failure --------------------------------------------------------------------------------

  test "PF12 NI2 the trays of a network still being imported are left alone, and are read once open",
       %{instance: instance, copy: copy, source: source} do
    job = queued(instance.actor, source.package, copy)
    load = &Composition.scheduled_deps/1

    # a poll after each step, as the notification of what was written asks for one
    run(step: fn name -> send(self(), {:polled, name, PendingTrays.poll(copy, load)}) && :ok end)

    assert job!(instance.actor, job).state == :done
    assert_received {:polled, "knowledge.claims", :idle}

    case PendingTrays.poll(copy, load) do
      :idle -> :ok
      {:ok, result} -> assert result.failed == []
    end

    assert PendingTrays.poll(copy, load) == :idle
  end

  describe "an import that fails" do
    test "NI8 a failure after any step leaves nothing and the id is free",
         %{instance: instance, copy: copy, source: source, vault: vault} do
      test = self()
      job = queued(instance.actor, source.package, copy <> "-names")
      run(step: &send(test, {:step, &1}))
      assert job!(instance.actor, job).state == :done

      # every step before the network is active, in order, once each
      names =
        Stream.repeatedly(fn ->
          receive do
            {:step, name} -> name
          after
            0 -> nil
          end
        end)
        |> Enum.take_while(&(&1 not in [nil, "activated"]))
        |> Enum.uniq()

      assert "reserved" in names and "knowledge.claims" in names and "knowledge.files" in names

      for name <- names do
        job = queued(instance.actor, source.package, copy)
        run(step: fn step -> if step == name, do: raise("injected"), else: :ok end)
        assert {name, job!(instance.actor, job).state} == {name, :failed}
        assert_nothing_left(copy, vault)
      end

      job = queued(instance.actor, source.package, copy)
      run()
      assert job!(instance.actor, job).state == :done
    end

    test "NI8 a server that dies leaves a job another one purges",
         %{instance: instance, copy: copy, source: source, vault: vault} do
      job = queued(instance.actor, source.package, copy)

      assert catch_throw(
               run(
                 step: fn
                   "knowledge.files" -> throw(:dies)
                   _ -> :ok
                 end
               )
             ) == :dies

      assert job!(instance.actor, job).state == :running
      assert left(copy) != []
      # its lease holds: nobody else takes it
      assert NetworkImports.run_once() == :idle

      expire_leases()
      run()
      assert %{state: :failed, failure: "interrupted"} = job!(instance.actor, job)
      assert_nothing_left(copy, vault)
    end

    test "NI9 a server that comes back after losing its lease destroys nothing and writes nothing",
         %{instance: instance, copy: copy, source: source} do
      first = queued(instance.actor, source.package, copy)
      test = self()

      other_server = fn ->
        expire_leases()
        run()
        second = queued(instance.actor, source.package, copy)
        run()
        send(test, {:second, second, left(copy)})
      end

      result =
        NetworkImports.run_once(
          step: fn
            "knowledge.claims" -> other_server.()
            _ -> :ok
          end
        )

      assert result == :lost
      assert_received {:second, second, written}
      assert job!(instance.actor, first).failure == "interrupted"
      assert job!(instance.actor, second).state == :done
      assert left(copy) == written
      {:ok, _, :active} = Composition.load_config(copy)
    end

    test "NI8 the same request twice is one import", %{instance: instance} do
      ask = %{request_id: req(), size: 10}
      {:ok, first} = NetworkImports.start(instance.actor, ask)
      {:ok, again} = NetworkImports.start(instance.actor, ask)
      assert first.id == again.id
      assert {:error, _} = NetworkImports.start(instance.actor, %{ask | size: 11})
      assert {:ok, %{state: :cancelled}} = NetworkImports.cancel(instance.actor, first.id)
      run()
    end

    test "NI14 an e-mail of a platform account is refused",
         %{instance: instance, source: source} do
      {:ok, job} =
        NetworkImports.start(instance.actor, %{
          request_id: req(),
          size: byte_size(source.package)
        })

      :ok = NetworkImports.put_part(instance.actor, job.id, 1, source.package)

      assert NetworkImports.submit(instance.actor, job.id, %{
               email: instance.email,
               network_id: nil
             }) == {:error, :account_not_eligible}

      {:ok, _} = NetworkImports.cancel(instance.actor, job.id)
      run()
    end
  end

  # -- two networks ------------------------------------------------------------------------------

  test "NI6 two networks with the same ids do not see each other, and files are sealed apart",
       %{instance: instance, copy: copy, source: source, vault: vault} do
    job = queued(instance.actor, source.package, copy)
    run()
    assert job!(instance.actor, job).state == :done

    in_copy = Composition.scheduled_deps(copy)
    cmd = %{request_id: req(), id: source.work_id, outcome: :done, reason: "Only here."}
    {:ok, _} = Close.run(in_copy, "boss", cmd)

    {:ok, here} = Get.run(in_copy, "boss", %{id: source.case_id})

    {:ok, there} =
      Get.run(Composition.scheduled_deps(source.network), "boss", %{id: source.case_id})

    assert {here.phase, there.phase} == {"ship", "plan"}

    sealed = fn network ->
      for path <- files(vault, network), Path.extname(path) != ".json", do: File.read!(path)
    end

    assert sealed.(copy) != []
    assert MapSet.disjoint?(MapSet.new(sealed.(copy)), MapSet.new(sealed.(source.network)))
    # the instance administrator opens nothing of it
    conn = init_test_session(build_conn(), %{"user_token" => instance.token})
    assert get(conn, "/n/#{copy}/claims").status in [302, 403, 404]
  end
end
