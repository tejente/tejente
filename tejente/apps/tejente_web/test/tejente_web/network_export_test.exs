defmodule TejenteWeb.NetworkExportTest do
  # The export of a whole network (SPRINT-180, ADR-157), on Postgres and the disk vault, through the adapters the
  # application runs with. Real connections: the rows of `knowledge` are read in a transaction of their own
  # isolation level, which a sandboxed one cannot set. It changes the environment of the node.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Exports.Application.{Download, Prepare, Remove, Request, Status, Sweep}
  alias Tejente.Knowledge.Exports.Infrastructure.{EctoExportStore, EctoPackageRows}
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.ExternalSystems.Infrastructure.Sealed
  alias Tejente.Knowledge.Infrastructure.ExportWorker
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Shared.Infrastructure.{NetworkStatusSubscriber, Repo}
  alias Tejente.Networks.Memberships.Application.RemoveMember
  alias Tejente.Networks.Networks.Application.{DeleteNetwork, ReadPackageRows, SuspendNetwork}
  alias Tejente.NetworksContracts.NetworkDeleted
  alias Tejente.Shared.Actor
  alias Tejente.Shared.NetworkPackage.Reader
  alias TejenteWeb.{Composition, ExportNotifier}
  alias TejenteWeb.Test.{AuthHelpers, NoLeakWorld}

  @endpoint TejenteWeb.Endpoint
  @url "https://hooks.export-target.example/inbound"
  @hidden_claim "Pangolin"
  # what must never be in a package: put in every place the classification leaves out (NX4)
  @secrets ~w(MARKER-signing-secret MARKER-pin-hash MARKER-draft-url MARKER-ai-key MARKER-mail-password
              MARKER-one-time-secret MARKER-secret-token MARKER-form-link MARKER-webhook-secret
              MARKER-webhook-url MARKER-invitation-hash)

  setup_all do
    real_connections()
    takes_exports()
    vault = use_disk_vault()
    server = start_server()

    workspace = Path.join(System.tmp_dir!(), "export-test-#{System.unique_integer([:positive])}")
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

    network = world.network
    # an admin by membership with none of the roles that read the restricted areas
    admin = AuthHelpers.create_user()
    add_member(network, admin, "auditor", [], true)

    seed_system(network, "extsys_out", "n8n")
    seed_secrets(network)
    notifies(world, "extsys_out")

    # a document of a restricted area shared with one member, who is not that admin
    NoLeakWorld.ok(
      NoLeakWorld.as(world, "boss", "custody", %{
        "action" => "deposit",
        "requestId" => unique("req"),
        "area" => "finanzas",
        "title" => "Shared ledger",
        "name" => "ledger.md",
        "text" => "the ledger shared with one person only",
        "shareWith" => ["asker"]
      })
    )

    %{world: world, network: network, admin: admin, vault: vault, workspace: workspace}
  end

  # -- helpers ------------------------------------------------------------------------------

  # the jobs are off in tests, which run the rounds themselves: asking must not be refused for that. Set here
  # and not in the configuration, since other tests replace this one of the node
  defp takes_exports do
    previous = Application.get_env(:tejente_web, Composition, [])

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.put(previous, :exports_off, false)
    )

    on_exit(fn -> Application.put_env(:tejente_web, Composition, previous) end)
  end

  defp deps(network), do: Composition.scheduled_deps(network)

  defp ask!(network, actor) do
    {:ok, export} = Request.run(deps(network), actor)
    export
  end

  defp prepare!(network, actor) do
    %{id: id} = ask!(network, actor)
    :ok = Prepare.run(deps(network), id)
    {:ok, exports} = Status.run(deps(network), actor)
    Enum.find(exports, &(&1.id == id))
  end

  defp conn_of(user), do: init_test_session(build_conn(), %{"user_token" => user.token})

  defp download(user, network, id),
    do: get(conn_of(user), "/n/#{network}/exports/#{id}/download")

  # the zip a download answers, written to a folder of the test
  defp saved!(user, network, id) do
    conn = download(user, network, id)
    assert conn.status == 200
    dir = Path.join(System.tmp_dir!(), "export-out-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    path = Path.join(dir, "export.zip")
    File.write!(path, conn.resp_body)
    path
  end

  defp opened!(path) do
    collections = EctoPackageRows.collections() ++ ReadPackageRows.collections()
    {:ok, package} = Reader.open(path, collections: collections)
    assert Reader.verify(package) == :ok
    package
  end

  defp lines(package, name) do
    {:ok, read} = Reader.reduce_collection(package, name, [], &[&1 | &2])
    Enum.reverse(read)
  end

  # every entry, unpacked
  defp unpacked(path) do
    out = path <> ".d"
    {_, 0} = System.cmd("unzip", ["-q", path, "-d", out])

    for file <- Path.wildcard(Path.join(out, "**"), match_dot: true),
        File.regular?(file),
        do: {Path.relative_to(file, out), File.read!(file)}
  end

  defp count(table, network) do
    [[n]] = Repo.query!("SELECT count(*) FROM #{table} WHERE network_id = $1", [network]).rows
    n
  end

  defp sha(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp vault_files(vault, network) do
    for path <- Path.wildcard(Path.join([vault, network, "**"]), match_dot: true),
        File.regular?(path),
        # the record of each file, beside it, says nothing of its content
        Path.extname(path) != ".json",
        do: path
  end

  defp code({:error, %DomainError{code: code}}), do: code

  # a small network with one document and an admin, for what changes a network
  defp own_network do
    network = create_network(unique("exp"))
    admin = AuthHelpers.create_user()
    add_member(network, admin, "boss", [], true)
    token = member(network, "writer", :person, ["role:partner"], nil, true)
    server = start_server()
    deposit(server.port, token, network, "plan.md", "a very private plan of the house")
    %{network: network, admin: admin, token: token, port: server.port}
  end

  defp deposit(port, token, network, name, text) do
    %{error?: false, body: body} =
      call(port, token, network, "custody", %{
        "action" => "deposit",
        "requestId" => unique("req"),
        "area" => "projects",
        "title" => name,
        "name" => name,
        "text" => text
      })

    body["documentId"]
  end

  defp seed_system(network, id, name) do
    d = deps(network)

    system = %ExternalSystem{
      id: id,
      name: name,
      created_by: "boss",
      created_at: DateTime.utc_now(),
      confirmed: %Endpoint{url: @url, secret: "MARKER-signing-secret", areas: :all}
    }

    d.uow.in_areas(d.scope, [], &d.external_systems.insert(&1, system))

    Repo.query!(
      "UPDATE knowledge.external_systems SET draft_sealed = $3 WHERE network_id = $1 AND id = $2",
      [
        network,
        id,
        Sealed.seal("#{network}|#{id}|draft", %{
          url: "https://MARKER-draft-url.example",
          secret: "x"
        })
      ]
    )
  end

  # straight to the tables: what matters is that whatever sits in them does not travel
  defp seed_secrets(network) do
    sql = fn statement, params -> Repo.query!(statement, [network | params]) end

    sql.(
      "INSERT INTO knowledge.external_system_pins (network_id, id, system_id, requester, email, salt, " <>
        "pin_hash, expires_at, inserted_at) VALUES ($1, 'pin_1', 'extsys_out', 'boss', 'a@b.example', " <>
        "$2, $3, now(), now())",
      ["salt", "MARKER-pin-hash"]
    )

    sql.(
      "INSERT INTO networks.ai_keys (network_id, secret, last4, updated_at) VALUES ($1, $2, '1234', now())",
      ["MARKER-ai-key"]
    )

    sql.(
      "INSERT INTO networks.mail_settings (network_id, provider, sender, secret, updated_at) " <>
        "VALUES ($1, 'resend', 'no-reply@example.com', $2, now())",
      ["MARKER-mail-password"]
    )

    sql.(
      "INSERT INTO knowledge.secrets (network_id, id, owner, owner_user_id, channel, subject, token_hash, " <>
        "ciphertext, state, created_at, expires_at) VALUES ($1, 'secret_x', 'boss', 'u', 'web', 's', $2, " <>
        "$3, 'pending', now(), now())",
      ["MARKER-secret-token", "MARKER-one-time-secret"]
    )

    sql.(
      "INSERT INTO knowledge.form_links (network_id, id, form_id, token_hash, data) " <>
        "VALUES ($1, 'link_x', 'form_x', $2, $3)",
      ["MARKER-form-link", %{"f" => %{}}]
    )

    sql.(
      "INSERT INTO knowledge.event_subscriptions (network_id, id, name, arguments, url, secret, principal, " <>
        "member_id) VALUES ($1, 'sub_x', 'knowledge.claim', $2, $3, $4, 'p', 'boss')",
      [%{}, "https://MARKER-webhook-url.example", "MARKER-webhook-secret"]
    )

    sql.(
      "INSERT INTO networks.invitations (id, network_id, email, actor_id, kind, token_hash, created_by, " <>
        "expires_at, status, inserted_at, updated_at) VALUES ($2, $1, 'x@y.example', 'x', 'person', $3, " <>
        "'boss', now(), 'pending', now(), now())",
      [unique("inv"), "MARKER-invitation-hash"]
    )
  end

  # a workflow that tells the external system (`notifies`, ADR-142)
  defp notifies(world, system) do
    NoLeakWorld.ok(
      NoLeakWorld.as(world, "boss", "workflow", %{
        "action" => "create",
        "requestId" => unique("req"),
        "area" => "comercial",
        "name" => "Telling",
        "phases" => [
          %{
            "name" => "Draft",
            "responsible" => %{"person" => "boss"},
            "closes" => "A draft",
            "workTitle" => "Draft {case}"
          }
        ],
        "notifies" => [%{"system" => system, "events" => [%{"event" => "case.started"}]}]
      })
    )
  end

  # -- the package ---------------------------------------------------------------------------

  describe "the package of a rich network" do
    setup %{network: network, admin: admin} do
      export = prepare!(network, admin.actor)
      assert export.state == :ready, inspect(export)
      path = saved!(admin, network, export.id)
      %{export: export, path: path, package: opened!(path)}
    end

    test "NX3 the manifest counts what the tables hold", %{package: package, network: network} do
      for name <- EctoPackageRows.collections() ++ ReadPackageRows.collections(),
          name != "knowledge.files" do
        table = if name == "networks.networks", do: nil, else: name
        written = package.manifest.collections[name]
        assert written == length(lines(package, name)), name
        if table, do: assert(written == count(table, network), name)
      end

      assert [%{"id" => ^network}] = lines(package, "networks.networks")

      for name <- ~w(knowledge.claims knowledge.documents knowledge.events networks.memberships
                     knowledge.workflow_versions knowledge.skill_versions) do
        assert package.manifest.collections[name] > 0, name
      end
    end

    test "NX6 every document is there with its hash and every file with its name and media type",
         %{package: package} do
      files = Map.new(lines(package, "knowledge.files"), &{&1["sha256"], &1})

      versions =
        for line <- lines(package, "knowledge.documents"),
            version <- line["data"]["f"]["versions"] |> List.wrap(),
            ref = (version["$am"] || version["f"] || %{})["vault_ref"],
            ref != nil,
            do: String.replace_prefix(ref, "vault_", "")

      assert versions != []

      for sha <- versions do
        assert {:ok, bytes} =
                 Reader.reduce_file(package, sha, "", &(&2 <> &1))

        assert sha(bytes) == sha
        assert %{"name" => name, "media_type" => type} = files[sha]
        assert is_binary(name) and is_binary(type)
      end

      assert Enum.any?(files, fn {_, file} -> file["name"] == "minutes.md" end)

      assert package.manifest.missing == []
    end

    test "NX4 no secret of any place left out is in the bytes of any entry",
         %{path: path, world: world} do
      entries = unpacked(path)
      assert length(entries) > 10

      secrets =
        @secrets ++
          Map.values(world.tokens) ++ Enum.map(Map.values(world.tokens), &sha/1)

      for {name, bytes} <- entries, secret <- secrets do
        for form <- [secret, Base.encode64(secret), Base.encode16(secret, case: :lower)] do
          refute String.contains?(bytes, form), "#{secret} is in #{name}"
        end
      end
    end

    test "NX3 follows, subscriptions, systems with their address and notifies travel",
         %{package: package} do
      assert lines(package, "knowledge.workflow_follows") != []
      assert lines(package, "knowledge.subscriptions") != []

      assert [system] = lines(package, "knowledge.external_systems")
      assert system["address"] == @url
      refute Map.has_key?(system, "confirmed_sealed")
      refute Map.has_key?(system, "draft_sealed")

      versions = lines(package, "knowledge.workflow_versions")
      assert Enum.any?(versions, &(inspect(&1["notifies"]) =~ "extsys_out"))
    end

    test "NX3 a claim and a document the administrator cannot see travel",
         %{package: package, world: world, network: network, admin: admin} do
      {:ok, config, _} = Composition.load_config(network)
      claim = world.ids["res_claim"]
      d = Composition.deps(network, config)
      [%{roles: roles}] = [config.actors["auditor"]]
      assert roles == []
      assert d.scope.network_id == network
      refute "role:director" in roles
      assert admin.actor.kind == :user

      assert Enum.any?(lines(package, "knowledge.claims"), &(&1["id"] == claim))
      assert inspect(lines(package, "knowledge.claims")) =~ @hidden_claim

      documents = inspect(lines(package, "knowledge.documents"), limit: :infinity)
      assert documents =~ "Quetzal minutes"
      assert documents =~ "Shared ledger"
    end

    test "NX3 members travel with their e-mail and no account", %{package: package, admin: admin} do
      members = lines(package, "networks.memberships")
      auditor = Enum.find(members, &(&1["actor_id"] == "auditor"))
      assert auditor["email"] == admin.email
      refute Enum.any?(members, &Map.has_key?(&1, "user_id"))
    end

    test "NX10 what the server keeps opens as no zip and holds no known text",
         %{vault: vault, network: network, export: export} do
      stored = vault_files(vault, network)
      assert stored != []
      [%{ref: "vault_" <> hex = ref}] = [EctoExportStore.get(deps(network).scope, export.id)]
      [file] = Enum.filter(stored, &String.contains?(&1, hex))
      bytes = File.read!(file)

      for text <- ["PK\x03\x04", "manifest.json", @hidden_claim, "knowledge.claims", @url] do
        refute String.contains?(bytes, text), "#{inspect(text)} can be read in what is kept"
      end

      assert {:error, _} = :zip.unzip(String.to_charlist(file), [:memory])
      # and it is not a document: custody does not list it
      refute Enum.any?(
               deps(network).documents.list(deps(network).scope, %{}),
               &Enum.any?(&1.versions, fn v -> v.vault_ref == ref end)
             )
    end

    test "NX12 nothing of it stays on disk once made", %{workspace: workspace} do
      assert File.ls!(workspace) == []
      assert Bitwise.band(File.stat!(workspace).mode, 0o777) == 0o700
    end

    test "NX10 a download is an attachment that nothing keeps and no type is guessed of",
         %{network: network, admin: admin, export: export} do
      conn = download(admin, network, export.id)
      assert conn.status == 200

      assert [disposition] = Plug.Conn.get_resp_header(conn, "content-disposition")
      assert disposition =~ "attachment"
      assert disposition =~ "#{network}-export-"
      assert Plug.Conn.get_resp_header(conn, "x-content-type-options") == ["nosniff"]
      assert Plug.Conn.get_resp_header(conn, "cache-control") == ["no-store"]
      assert byte_size(conn.resp_body) == export.size
    end
  end

  # -- who ----------------------------------------------------------------------------------

  describe "who may ask, see, download and remove" do
    setup %{network: network, admin: admin} do
      export = prepare!(network, admin.actor)
      assert export.state == :ready, inspect(export)
      %{export: export}
    end

    defp refused(actor, network, user, id) do
      d = deps(network)
      assert code(Request.run(d, actor)) == :forbidden
      assert code(Status.run(d, actor)) == :forbidden
      assert code(Download.run(d, actor, id)) == :forbidden
      assert code(Remove.run(d, actor, id)) == :forbidden
      if user, do: assert(download(user, network, id).status == 404)
    end

    test "NX2 a member who is no administrator is refused", %{network: network, export: export} do
      user = AuthHelpers.create_user()
      add_member(network, user, unique("plain"))
      refused(user.actor, network, user, export.id)
    end

    test "NX2 an API key of the administrator is refused",
         %{network: network, export: export, world: world} do
      key = Actor.agent("key-1", "agent", ~w(networks.member.manage), user_id(network, "boss"))
      refused(key, network, nil, export.id)

      conn =
        build_conn()
        |> Plug.Conn.put_req_header("authorization", "Bearer " <> world.tokens["boss"])
        |> get("/n/#{network}/exports/#{export.id}/download")

      assert conn.status in [302, 404]
      refute conn.resp_body =~ "PK"
    end

    test "NX2 the administrator of another network is refused",
         %{network: network, export: export} do
      other = create_network(unique("other"))
      user = AuthHelpers.create_user()
      add_member(other, user, "boss", [], true)
      refused(user.actor, network, user, export.id)
      # nor does the id of one network say anything in the other
      assert download(user, other, export.id).status == 404
    end

    test "NX2 the instance account, with no membership, is refused",
         %{network: network, export: export} do
      user = AuthHelpers.create_user(["admin"])
      refused(user.actor, network, user, export.id)
    end

    test "NX2 who stops being an administrator cannot download what is ready",
         %{network: network, export: export} do
      user = AuthHelpers.create_user()
      actor_id = unique("leaving")
      add_member(network, user, actor_id, [], true)
      assert download(user, network, export.id).status == 200

      Repo.query!(
        "UPDATE networks.memberships SET admin = false WHERE network_id = $1 AND actor_id = $2",
        [network, actor_id]
      )

      assert download(user, network, export.id).status == 404
    end

    test "NX2 nobody signed in gets nothing", %{network: network, export: export} do
      conn = get(build_conn(), "/n/#{network}/exports/#{export.id}/download")
      assert conn.status in [302, 404]
      refute conn.resp_body =~ "PK"
    end

    test "NX13 the admin log records the request, each download and the removal",
         %{network: network, admin: admin, export: export} do
      assert download(admin, network, export.id).status == 200
      {:ok, _} = Remove.run(deps(network), admin.actor, export.id)
      deliver_events()

      logged =
        Repo.query!(
          "SELECT event, by, detail->>'exportId' FROM networks.admin_log " <>
            "WHERE network_id = $1 AND detail->>'exportId' = $2 ORDER BY id",
          [network, export.id]
        ).rows

      assert Enum.sort(logged) ==
               Enum.sort([
                 ["export.requested", "auditor", export.id],
                 ["export.downloaded", "auditor", export.id],
                 ["export.removed", "auditor", export.id]
               ])
    end

    test "NX11 the other administrators are told by mail, without content or link",
         %{network: network, admin: admin} do
      other = AuthHelpers.create_user()
      add_member(network, other, unique("second"), [], true)
      capture_mail(network)
      flush_mail()

      :ok = ExportNotifier.deliver(network, admin.actor, "auditor")
      mails = flush_mail()
      to = Enum.map(mails, & &1.to)

      assert other.email in to
      refute admin.email in to
      [mail | _] = Enum.filter(mails, &(&1.to == other.email))
      refute mail.text =~ "http"
      refute mail.text =~ @hidden_claim
      assert mail.text =~ "auditor"
    end
  end

  # the instance sends to the test; the seeded mail of the network, which sends nowhere, is taken away
  defp capture_mail(network) do
    Repo.query!("DELETE FROM networks.mail_settings WHERE network_id = $1", [network])
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: TejenteWeb.Test.MailCapture,
      notify: self(),
      public_url: "http://localhost"
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)
  end

  defp user_id(network, actor_id), do: user_id_of(network, actor_id)

  defp flush_mail(acc \\ []) do
    receive do
      {:mail, message} -> flush_mail([message | acc])
    after
      200 -> Enum.reverse(acc)
    end
  end

  # the events of `knowledge` to `networks`, delivered as the release does
  defp deliver_events do
    alias Tejente.KnowledgeContracts.NetworkExportActed
    alias Tejente.Networks.AdminLog.Infrastructure.KnowledgeSubscriber

    for [payload] <-
          Repo.query!(
            "SELECT payload FROM knowledge.domain_events WHERE name = $1 ORDER BY position",
            [NetworkExportActed.name()]
          ).rows do
      {:ok, event} = NetworkExportActed.from_map(payload)
      :ok = KnowledgeSubscriber.handle(event)
    end
  end

  # -- suspended, deleted, expiry -------------------------------------------------------------

  test "NX14 a suspended network is exported and downloaded" do
    %{network: network, admin: admin} = own_network()

    {:ok, _} =
      SuspendNetwork.run(%{actor: Actor.user("root", ~w(networks.network.suspend)), id: network})

    export = prepare!(network, admin.actor)
    assert export.state == :ready, inspect(export)
    assert download(admin, network, export.id).status == 200
  end

  test "NX9 NX14 a deleted network has no export, no file and no row, and takes no new one",
       %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    export = prepare!(network, admin.actor)
    d = deps(network)
    assert count("knowledge.network_exports", network) == 1

    # the vault a release configures for the purge of a deleted network (TN10)
    previous = Application.get_env(:tejente_knowledge, :vault)

    Application.put_env(
      :tejente_knowledge,
      :vault,
      Tejente.Knowledge.Shared.Infrastructure.DiskVault
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, :vault, previous),
        else: Application.delete_env(:tejente_knowledge, :vault)
    end)

    {:ok, _} =
      DeleteNetwork.run(%{actor: Actor.user("root", ~w(networks.network.delete)), id: network})

    :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: network})

    assert count("knowledge.network_exports", network) == 0
    assert vault_files(vault, network) == []
    assert code(Request.run(d, admin.actor)) in [:forbidden, :not_found]
    assert download(admin, network, export.id).status == 404
  end

  test "NX9 after seven days neither its file nor its row stays", %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    export = prepare!(network, admin.actor)
    d = deps(network)
    [_ | _] = before = vault_files(vault, network)
    "vault_" <> hex = EctoExportStore.get(d.scope, export.id).ref
    assert Enum.any?(before, &String.contains?(&1, hex))

    later = fn days ->
      Process.put(:export_clock, days * 86_400 + 60)
      %{d | clock: __MODULE__.Clock}
    end

    :ok = Sweep.run(later.(6))
    assert {:ok, [%{state: :ready}]} = Status.run(later.(6), admin.actor)

    assert {:ok, [%{state: :expired}]} = Status.run(later.(7), admin.actor)
    assert code(Download.run(later.(7), admin.actor, export.id)) == :not_found
    :ok = Sweep.run(later.(7))

    assert count("knowledge.network_exports", network) == 0
    refute Enum.any?(vault_files(vault, network), &String.contains?(&1, hex))
    # the documents of the network stay
    assert length(vault_files(vault, network)) == length(before) - 1
  end

  test "NX9 a new export replaces the ready one once it is ready", %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    first = prepare!(network, admin.actor)
    d = deps(network)
    "vault_" <> hex = EctoExportStore.get(d.scope, first.id).ref
    %{id: second} = ask!(network, admin.actor)

    # the ready one stays until the new one is
    assert download(admin, network, first.id).status == 200
    :ok = Prepare.run(deps(network), second)

    assert {:ok, [%{id: ^second, state: :ready}]} = Status.run(deps(network), admin.actor)
    assert download(admin, network, first.id).status == 404
    refute Enum.any?(vault_files(vault, network), &String.contains?(&1, hex))
    assert count("knowledge.network_exports", network) == 1
  end

  # -- one snapshot -------------------------------------------------------------------------

  test "NX5 what is written while the rows are read is in none of them, and nothing is left dangling" do
    %{network: network, admin: admin, token: token, port: port} = own_network()
    %{id: id} = ask!(network, admin.actor)
    test = self()

    # writes between one table and the next: the claim of a document deposited then must not travel without it
    turn = fn read ->
      send(test, :reading)
      read.()
    end

    d = deps(network)

    d = %{
      d
      | package_rows: __MODULE__.WritingRows,
        network_source: d.network_source
    }

    Process.put(:write_during, fn ->
      deposit(port, token, network, "during.md", "written while the export reads")
    end)

    :ok = Prepare.run(d, id, turn: turn)
    assert_received :reading

    export = Enum.find(elem(Status.run(deps(network), admin.actor), 1), &(&1.id == id))
    assert export.state == :ready, inspect(export)
    package = opened!(saved!(admin, network, id))

    assert count("knowledge.documents", network) == 2
    assert length(lines(package, "knowledge.documents")) == 1
    refute inspect(lines(package, "knowledge.events")) =~ "during.md"
    assert_references_closed(package)
  end

  test "NX5 writes that race the export leave no reference to an object not in the package" do
    %{network: network, admin: admin, token: token, port: port} = own_network()
    %{id: id} = ask!(network, admin.actor)
    stop = :atomics.new(1, [])

    writer =
      Task.async(fn ->
        Enum.reduce_while(1..60, 0, fn n, written ->
          if :atomics.get(stop, 1) == 1 do
            {:halt, written}
          else
            document = deposit(port, token, network, "d#{n}.md", "document number #{n}")

            call(port, token, network, "propose", %{
              "requestId" => unique("req"),
              "type" => "new",
              "area" => "projects",
              "text" => "Claim number #{n} of the race stands.",
              "source" => %{"location" => "drive://race", "excerpt" => "n#{n}"},
              "links" => [%{"type" => "document", "id" => document}]
            })

            {:cont, written + 1}
          end
        end)
      end)

    Process.sleep(300)
    :ok = Prepare.run(deps(network), id)
    :atomics.put(stop, 1, 1)
    assert Task.await(writer, 60_000) > 0

    export = Enum.find(elem(Status.run(deps(network), admin.actor), 1), &(&1.id == id))
    assert export.state == :ready, inspect(export)
    assert_references_closed(opened!(saved!(admin, network, id)))
  end

  defp assert_references_closed(package) do
    ids = fn name -> MapSet.new(lines(package, name), & &1["id"]) end
    claims = ids.("knowledge.claims")
    documents = ids.("knowledge.documents")

    for state <- lines(package, "knowledge.claim_states"),
        do: assert(MapSet.member?(claims, state["claim_id"] || state["id"]))

    for fragment <- lines(package, "knowledge.claim_fragments"),
        do: assert(MapSet.member?(claims, fragment["claim_id"]))

    for line <- lines(package, "knowledge.document_fragments"),
        do: assert(MapSet.member?(documents, line["document_id"]))

    held = MapSet.new(lines(package, "knowledge.files"), & &1["sha256"])
    missing = MapSet.new(package.manifest.missing, & &1.sha256)

    for line <- lines(package, "knowledge.claims") ++ lines(package, "knowledge.documents"),
        [sha] <-
          Regex.scan(~r/vault_([0-9a-f]{64})/, inspect(line, limit: :infinity),
            capture: :all_but_first
          ),
        do: assert(MapSet.member?(held, sha) or MapSet.member?(missing, sha))
  end

  # -- a server that dies -------------------------------------------------------------------

  test "NX8 a server that dies half way leaves its work to another, and one file is left",
       %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)
    d = deps(network)
    before = length(vault_files(vault, network))
    test = self()

    # the first server keeps the package and never comes back to say it is ready
    dying = %{d | exports: __MODULE__.Hanging}
    Application.put_env(:tejente_web, :export_test, test)
    {pid, ref} = spawn_monitor(fn -> Prepare.run(dying, id) end)
    assert_receive :stored, 30_000

    # another server cannot take it while the lease lasts
    assert Prepare.run(deps(network), id) == :busy

    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, _, _, :killed}

    Repo.query!(
      "UPDATE knowledge.network_exports SET lease_until = clock_timestamp() - interval '1 second' " <>
        "WHERE network_id = $1",
      [network]
    )

    # the round takes the oldest waiting of any network: only this one is left waiting
    Repo.query!("DELETE FROM knowledge.network_exports WHERE network_id <> $1", [network])
    :ok = ExportWorker.round(&deps/1, EctoExportStore)

    assert {:ok, [%{id: ^id, state: :ready}]} = Status.run(deps(network), admin.actor)
    assert length(vault_files(vault, network)) == before + 1
    assert File.ls!(Application.fetch_env!(:tejente_knowledge, :export_dir)) == []
    assert download(admin, network, id).status == 200
    Application.delete_env(:tejente_web, :export_test)
  end

  # -- failing ------------------------------------------------------------------------------

  test "NX12 no room on the disk fails saying so and leaves nothing", %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)
    before = vault_files(vault, network)

    :ok = Prepare.run(deps(network), id, write: fn _, _ -> {:error, :enospc} end)

    assert {:ok, [%{state: :failed, failure: "no_space"}]} =
             Status.run(deps(network), admin.actor)

    assert vault_files(vault, network) == before
    assert File.ls!(Application.fetch_env!(:tejente_knowledge, :export_dir)) == []
  end

  test "NX6 a file that cannot be read fails the export and names the document",
       %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    [path] = vault_files(vault, network)
    File.write!(path, "broken")

    export = prepare!(network, admin.actor)
    assert %{state: :failed, failure: "file_unreadable", failure_detail: named} = export
    [%{id: document}] = deps(network).documents.list(deps(network).scope, %{})
    assert named == document
  end

  test "NX6 a file shredded with its document retired is listed as missing", %{vault: _} do
    %{network: network, admin: admin, token: token, port: port} = own_network()
    [%{id: document}] = deps(network).documents.list(deps(network).scope, %{})

    %{error?: false} =
      call(port, token, network, "custody", %{
        "action" => "retire",
        "requestId" => unique("req"),
        "documentId" => document
      })

    export = prepare!(network, admin.actor)
    assert export.state == :ready, inspect(export)
    package = opened!(saved!(admin, network, export.id))

    assert [%{reason: "retired", documents: [^document]}] = package.manifest.missing
  end

  test "NX7 a row that is not as it should be fails the export naming it" do
    %{network: network, admin: admin} = own_network()
    seed_system(network, "extsys_broken", "broken")

    Repo.query!(
      "UPDATE knowledge.external_systems SET confirmed_sealed = $2 WHERE network_id = $1",
      [network, :crypto.strong_rand_bytes(60)]
    )

    assert %{state: :failed, failure: "bad_row", failure_detail: detail} =
             prepare!(network, admin.actor)

    assert detail == "knowledge.external_systems extsys_broken"
  end

  test "NX7 every redacted column of real rows is redacted" do
    %{network: network, admin: admin} = own_network()

    rows = [
      {"gaps", "data", %{"f" => %{"vector" => [0.5, 0.25], "question" => "q"}}},
      {"subscriptions", "data",
       %{"f" => %{"target" => %{"$am" => %{"vector" => [0.5], "question" => "q"}}}}},
      {"entities", "data", %{"f" => %{"webhook_url" => "https://MARKER-entity-hook.example"}}},
      {"work_items", "data", %{"f" => %{"claim" => %{"holder" => "MARKER-claim"}}}}
    ]

    for {table, column, value} <- rows do
      d = deps(network)

      extra =
        Repo.query!(
          "SELECT column_name, data_type FROM information_schema.columns WHERE table_schema = " <>
            "'knowledge' AND table_name = $1 AND is_nullable = 'NO' AND column_default IS NULL " <>
            "AND is_identity = 'NO' AND column_name NOT IN ('network_id', $2)",
          [table, column]
        ).rows

      names = Enum.map(extra, &hd/1)
      values = Enum.map(extra, fn [name, type] -> filler(name, type) end)
      columns = ["network_id", column | names]
      holes = Enum.map_join(1..length(columns), ", ", &"$#{&1}")
      quoted = Enum.map_join(columns, ", ", &~s("#{&1}"))

      Repo.query!(
        "INSERT INTO knowledge.#{table} (#{quoted}) VALUES (#{holes})",
        [d.scope.network_id, value | values]
      )
    end

    export = prepare!(network, admin.actor)
    assert export.state == :ready, inspect(export)
    package = opened!(saved!(admin, network, export.id))

    for {table, column, _} <- rows do
      [line] = lines(package, "knowledge.#{table}")
      json = JSON.encode!(line[column])
      refute json =~ "vector"
      refute json =~ "MARKER"
      refute json =~ "webhook_url"
    end
  end

  test "NX12 no room in the vault fails saying so and leaves nothing", %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)
    before = vault_files(vault, network)
    key = Tejente.Knowledge.Shared.Infrastructure.DiskVault
    disk = Application.fetch_env!(:tejente_knowledge, key)
    on_exit(fn -> Application.put_env(:tejente_knowledge, key, disk) end)
    full = Keyword.put(disk, :write, fn _, _ -> {:error, :enospc} end)
    Application.put_env(:tejente_knowledge, key, full)

    :ok = Prepare.run(deps(network), id)

    assert {:ok, [%{state: :failed, failure: "no_space"}]} =
             Status.run(deps(network), admin.actor)

    assert vault_files(vault, network) == before
    assert File.ls!(Application.fetch_env!(:tejente_knowledge, :export_dir)) == []
  end

  test "NX12 a package past a limit of the format fails with the entry that passed it" do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)

    :ok = Prepare.run(deps(network), id, limits: [max_line_bytes: 20])

    assert {:ok, [%{state: :failed, failure: "too_large", failure_detail: detail}]} =
             Status.run(deps(network), admin.actor)

    assert detail =~ "line_too_long data/"
  end

  test "NX5 a read of the rows longer than its limit fails and says so" do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)
    previous = Application.get_env(:tejente_knowledge, EctoPackageRows)
    Application.put_env(:tejente_knowledge, EctoPackageRows, max_seconds: 1)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, EctoPackageRows, previous),
        else: Application.delete_env(:tejente_knowledge, EctoPackageRows)
    end)

    test = self()

    # another session holds a table for longer than the read may last
    holder =
      Task.async(fn ->
        Repo.transaction(
          fn ->
            Repo.query!("LOCK TABLE knowledge.claims IN ACCESS EXCLUSIVE MODE")
            send(test, :locked)

            receive do
              :release -> :ok
            end
          end,
          timeout: 60_000
        )
      end)

    assert_receive :locked, 5_000
    started = System.monotonic_time(:millisecond)
    :ok = Prepare.run(deps(network), id)
    assert System.monotonic_time(:millisecond) - started < 20_000
    send(holder.pid, :release)
    Task.await(holder)

    assert {:ok, [%{state: :failed, failure: "too_slow"}]} =
             Status.run(deps(network), admin.actor)
  end

  test "NX5 networks changing under the read is read again, and after three times it fails" do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)

    :ok = Prepare.run(%{deps(network) | network_source: __MODULE__.Restless}, id)

    assert {:ok, [%{state: :failed, failure: "network_changed"}]} =
             Status.run(deps(network), admin.actor)

    # once it stops changing, one read of it is taken
    %{id: id} = ask!(network, admin.actor)
    Process.put(:restless, 2)
    :ok = Prepare.run(%{deps(network) | network_source: __MODULE__.Restless}, id)
    assert {:ok, [%{id: ^id, state: :ready}]} = Status.run(deps(network), admin.actor)
  end

  test "NX8 one that every server dies preparing ends as failed" do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)

    Repo.query!("UPDATE knowledge.network_exports SET attempts = 3 WHERE network_id = $1", [
      network
    ])

    :ok = Prepare.run(deps(network), id)

    assert {:ok, [%{state: :failed, failure: "interrupted"}]} =
             Status.run(deps(network), admin.actor)
  end

  test "NX1 one at a time, with its progress, and it can be removed while prepared" do
    %{network: network, admin: admin} = own_network()
    first = ask!(network, admin.actor)
    assert %{state: :preparing, progress: %{"step" => "waiting"}} = first
    assert ask!(network, admin.actor).id == first.id
    assert count("knowledge.network_exports", network) == 1

    {:ok, _} = Remove.run(deps(network), admin.actor, first.id)
    assert {:ok, []} = Status.run(deps(network), admin.actor)
    assert Prepare.run(deps(network), first.id) == :busy
    assert count("knowledge.network_exports", network) == 0
    assert ask!(network, admin.actor).id != first.id
  end

  test "NX8 the background process makes what is asked for" do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)

    start_supervised!(
      {ExportWorker, interval: 100, deps: {TejenteWeb.Composition, :scheduled_deps}}
    )

    assert wait_until(fn ->
             match?(
               {:ok, [%{id: ^id, state: :ready}]},
               Status.run(deps(network), admin.actor)
             )
           end)
  end

  # -- a server that lost its lease (NX8) ------------------------------------------------------

  defp lose_lease(network) do
    Repo.query!(
      "UPDATE knowledge.network_exports SET lease_until = clock_timestamp() - interval '1 second' " <>
        "WHERE network_id = $1",
      [network]
    )
  end

  # what server A does while it is stalled: `meanwhile` runs, then its read of the rows fails
  defp stalled_then_failing(network, id, meanwhile) do
    Process.put(:stalled, fn ->
      lose_lease(network)
      meanwhile.()
    end)

    :ok = Prepare.run(%{deps(network) | package_rows: __MODULE__.Stalled}, id)
  end

  test "NX8 a server that lost its lease and fails touches nothing of the export another made",
       %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)
    before = length(vault_files(vault, network))

    stalled_then_failing(network, id, fn ->
      fn -> :ok = Prepare.run(deps(network), id) end |> Task.async() |> Task.await(60_000)
    end)

    assert {:ok, [%{id: ^id, state: :ready}]} = Status.run(deps(network), admin.actor)
    assert length(vault_files(vault, network)) == before + 1
    assert download(admin, network, id).status == 200
  end

  test "NX8 nor of one another server is still preparing and already stored", %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)
    before = length(vault_files(vault, network))
    test = self()
    other = %{deps(network) | exports: __MODULE__.Held}

    stalled_then_failing(network, id, fn ->
      Process.put(
        :other,
        Task.async(fn ->
          Process.put(:held_for, test)
          Prepare.run(other, id)
        end)
      )

      assert_receive :stored, 30_000
    end)

    assert length(vault_files(vault, network)) == before + 1
    task = Process.get(:other)
    send(task.pid, :go)
    assert Task.await(task, 60_000) == :ok

    assert {:ok, [%{id: ^id, state: :ready}]} = Status.run(deps(network), admin.actor)
    assert length(vault_files(vault, network)) == before + 1
    assert download(admin, network, id).status == 200
  end

  test "NX8 a server that stores after losing its lease leaves no file", %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)
    before = length(vault_files(vault, network))

    Process.put(:stalled, fn ->
      lose_lease(network)
      fn -> :ok = Prepare.run(deps(network), id) end |> Task.async() |> Task.await(60_000)
    end)

    :ok = Prepare.run(%{deps(network) | vault: __MODULE__.StalledVault}, id)

    assert {:ok, [%{id: ^id, state: :ready}]} = Status.run(deps(network), admin.actor)
    assert length(vault_files(vault, network)) == before + 1
    assert download(admin, network, id).status == 200
  end

  test "NX8 nor one of an export removed while it was stalled", %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)
    before = length(vault_files(vault, network))

    Process.put(:stalled, fn ->
      lose_lease(network)
      {:ok, _} = Remove.run(deps(network), admin.actor, id)
    end)

    :ok = Prepare.run(%{deps(network) | vault: __MODULE__.StalledVault}, id)

    assert count("knowledge.network_exports", network) == 0
    assert length(vault_files(vault, network)) == before
  end

  # -- what is told, and what is refused -------------------------------------------------------

  defp downloads_logged(network) do
    [[n]] =
      Repo.query!(
        "SELECT count(*) FROM knowledge.domain_events WHERE name = $1 " <>
          "AND payload->>'action' = 'downloaded' AND payload->>'network_id' = $2",
        [Tejente.KnowledgeContracts.NetworkExportActed.name(), network]
      ).rows

    n
  end

  defp tuned(overrides) do
    previous = Application.get_env(:tejente_knowledge, :overrides)
    Application.put_env(:tejente_knowledge, :overrides, overrides)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, :overrides, previous),
        else: Application.delete_env(:tejente_knowledge, :overrides)
    end)
  end

  test "NX13 a HEAD is not a download: nothing is sent and nothing logged" do
    %{network: network, admin: admin} = own_network()
    export = prepare!(network, admin.actor)
    conn = head(conn_of(admin), "/n/#{network}/exports/#{export.id}/download")

    assert conn.status == 200
    assert conn.resp_body == ""
    assert downloads_logged(network) == 0
    assert download(admin, network, export.id).status == 200
    assert downloads_logged(network) == 1
  end

  test "NX13 a download refused for want of a turn, or that cannot be opened, is not logged",
       %{vault: vault} do
    %{network: network, admin: admin} = own_network()
    before = vault_files(vault, network)
    export = prepare!(network, admin.actor)
    tuned(%{custody_chunk_bytes: 10, custody_concurrent_transfers: 0})

    assert download(admin, network, export.id).status == 503
    assert downloads_logged(network) == 0

    tuned(%{})
    [file] = vault_files(vault, network) -- before
    File.write!(file, "broken")
    assert download(admin, network, export.id).status == 409
    assert downloads_logged(network) == 0
  end

  test "NX10 a new export does not cut a download of the old one that is running" do
    %{network: network} = own_network()
    d = deps(network)
    content = :crypto.strong_rand_bytes(3_000_000)
    ref = "vault_" <> sha(content)

    meta = %{
      name: "network-export.zip",
      media_type: "application/zip",
      area: "_export",
      visibility: "_admin",
      retain_until: nil
    }

    {:ok, _} = d.vault.put_stream(d.scope, [content], meta, "sha256:" <> sha(content))
    %{stream: stream} = d.vault.open(d.scope, ref)

    {:suspended, first, rest} =
      Enumerable.reduce(stream, {:cont, nil}, fn piece, _ -> {:suspend, piece} end)

    :ok = d.vault.shred(d.scope, ref)
    assert IO.iodata_length(first) < byte_size(content)
    assert sha(IO.iodata_to_binary([first | drain(rest)])) == sha(content)
  end

  defp drain(rest) do
    case rest.({:cont, nil}) do
      {:suspended, piece, rest} -> [piece | drain(rest)]
      _ -> []
    end
  end

  test "NX1 with the background jobs off, asking is refused with the reason" do
    %{network: network, admin: admin} = own_network()
    previous = Application.get_env(:tejente_web, Composition, [])
    on_exit(fn -> Application.put_env(:tejente_web, Composition, previous) end)
    # what a node with `TEJENTE_JOBS_INTERVAL=0` composes
    Application.put_env(:tejente_web, Composition, Keyword.delete(previous, :exports_off))

    assert {:error, %DomainError{code: :exports_off, message: message}} =
             Request.run(deps(network), admin.actor)

    assert message =~ "TEJENTE_JOBS_INTERVAL"
    assert count("knowledge.network_exports", network) == 0
  end

  test "NX11 what stops the mail to the other administrators is logged" do
    %{network: network} = own_network()
    capture_mail(network)
    flush_mail()
    stranger = AuthHelpers.create_user()

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        :ok = ExportNotifier.deliver(network, stranger.actor, "nobody")
      end)

    assert log =~ "export notice not sent"
    assert log =~ network
    refute log =~ "@"
    assert flush_mail() == []
  end

  # -- the background process ------------------------------------------------------------------

  defp only_exports_of(networks) do
    Repo.query!("DELETE FROM knowledge.network_exports WHERE NOT (network_id = ANY($1))", [
      networks
    ])
  end

  test "NX8 an export whose network cannot be composed does not stop those of the others" do
    %{network: broken, admin: first} = own_network()
    %{network: network, admin: admin} = own_network()
    ask!(broken, first.actor)
    %{id: id} = ask!(network, admin.actor)
    only_exports_of([broken, network])

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        :ok =
          ExportWorker.round(
            fn
              ^broken -> raise "no configuration"
              other -> deps(other)
            end,
            EctoExportStore
          )
      end)

    assert log =~ broken
    assert {:ok, [%{id: ^id, state: :ready}]} = Status.run(deps(network), admin.actor)
  end

  test "NX9 a round of the process leaves no row and no file of what expired or was removed",
       %{vault: vault} do
    %{network: expired, admin: first} = own_network()
    %{network: removed, admin: second} = own_network()
    before = {vault_files(vault, expired), vault_files(vault, removed)}
    prepare!(expired, first.actor)
    gone = prepare!(removed, second.actor)
    only_exports_of([expired, removed])

    Repo.query!(
      "UPDATE knowledge.network_exports SET expires_at = now() - interval '1 second' " <>
        "WHERE network_id = $1",
      [expired]
    )

    # as a server that stopped right after marking it would leave it
    d = deps(removed)
    true = d.exports.remove(d.scope, gone.id, nil)

    :ok = ExportWorker.round(&deps/1, EctoExportStore)

    assert count("knowledge.network_exports", expired) == 0
    assert count("knowledge.network_exports", removed) == 0
    assert {vault_files(vault, expired), vault_files(vault, removed)} == before
  end

  test "NX5 a member removed during the export is still named among the reserved actors" do
    %{network: network, admin: admin} = own_network()
    %{id: id} = ask!(network, admin.actor)

    Process.put(:write_during, fn ->
      :ok =
        RemoveMember.run(%{actor: admin.actor, network: network, actor_id: "writer"})
    end)

    :ok = Prepare.run(%{deps(network) | package_rows: __MODULE__.WritingRows}, id)
    assert {:ok, [%{state: :ready}]} = Status.run(deps(network), admin.actor)
    package = opened!(saved!(admin, network, id))

    # the rows of `knowledge` name them, the members do not, the reserved actors do
    assert inspect(lines(package, "knowledge.documents"), limit: :infinity) =~ ~s("writer")
    refute "writer" in Enum.map(lines(package, "networks.memberships"), & &1["actor_id"])
    assert "writer" in Enum.map(lines(package, "networks.reserved_actors"), & &1["actor_id"])
  end

  defp wait_until(fun, tries \\ 300) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100) && wait_until(fun, tries - 1)
    end
  end

  defp filler(_, "timestamp with time zone"), do: DateTime.utc_now()
  defp filler(_, type) when type in ~w(bigint integer), do: 1
  defp filler(_, "jsonb"), do: %{}
  defp filler(_, "boolean"), do: false
  defp filler(_, "ARRAY"), do: []
  defp filler(_, _), do: "x"

  defmodule Clock do
    @moduledoc false
    def now(_scope), do: DateTime.add(DateTime.utc_now(), Process.get(:export_clock, 0))
  end

  # a network whose settings are never the same twice, for as many reads as it is told
  defmodule Restless do
    @moduledoc false
    @behaviour Tejente.Knowledge.Exports.Domain.NetworkSource

    @impl true
    def version, do: TejenteWeb.NetworkSource.version()

    @impl true
    def read(network) do
      {:ok, read} = TejenteWeb.NetworkSource.read(network)
      left = Process.get(:restless, 1_000)
      Process.put(:restless, left - 1)

      if left > 0 do
        {:ok,
         Enum.map(read, fn
           {"networks.settings", [line]} ->
             {"networks.settings", [Map.put(line, "version", System.unique_integer())]}

           other ->
             other
         end)}
      else
        {:ok, read}
      end
    end
  end

  defmodule WritingRows do
    @moduledoc false
    @behaviour Tejente.Knowledge.Exports.Domain.PackageRows
    alias Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows

    @impl true
    def collections, do: EctoPackageRows.collections()

    # after the first table is read, somebody else writes, and that write is committed before the next query
    @impl true
    def reduce(scope, acc, fun) do
      EctoPackageRows.reduce(scope, acc, fn name, lines, acc ->
        result = fun.(name, lines, acc)

        if write = Process.delete(:write_during) do
          write |> Task.async() |> Task.await(30_000)
        end

        result
      end)
    end
  end

  # a server whose read of the rows stops for as long as `:stalled` takes, and then fails
  defmodule Stalled do
    @moduledoc false
    def reduce(_scope, _acc, _fun) do
      Process.get(:stalled).()
      {:error, :too_slow}
    end
  end

  # a server that stalls before it hands the package to the vault
  defmodule StalledVault do
    @moduledoc false
    alias Tejente.Knowledge.Shared.Infrastructure.DiskVault

    defdelegate open(scope, ref), to: DiskVault
    defdelegate exists?(scope, ref), to: DiskVault
    defdelegate shred(scope, ref), to: DiskVault
    defdelegate purge(scope), to: DiskVault

    def put_stream(scope, content, meta, expected) do
      # only once: the server that takes over uses the vault as it is
      if stall = Process.delete(:stalled), do: stall.()
      DiskVault.put_stream(scope, content, meta, expected)
    end
  end

  # a server that waits to be told before it says its export is ready
  defmodule Held do
    @moduledoc false
    alias Tejente.Knowledge.Exports.Infrastructure.EctoExportStore, as: Store

    defdelegate claim(s, i, h, n), to: Store
    defdelegate renew(s, i, h, n, p), to: Store
    defdelegate add_ref(s, i, h, r), to: Store
    defdelegate get(s, i), to: Store
    defdelegate release(s, i, h), to: Store

    def finish(scope, id, holder, done) do
      send(Process.get(:held_for), :stored)

      receive do
        :go -> Store.finish(scope, id, holder, done)
      end
    end
  end

  defmodule Hanging do
    @moduledoc false
    alias Tejente.Knowledge.Exports.Infrastructure.EctoExportStore, as: Store

    defdelegate claim(s, i, h, n), to: Store
    defdelegate renew(s, i, h, n, p), to: Store
    defdelegate add_ref(s, i, h, r), to: Store
    defdelegate get(s, i), to: Store

    # the server stops answering after the vault kept the package
    def finish(_, _, _, _) do
      send(Application.get_env(:tejente_web, :export_test), :stored)
      Process.sleep(:infinity)
    end
  end
end
