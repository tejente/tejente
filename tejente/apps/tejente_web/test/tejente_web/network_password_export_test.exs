defmodule TejenteWeb.NetworkPasswordExportTest do
  # The export protected with a password (SPRINT-183, ADR-160), through the adapters the application runs with:
  # what the file is, and that the password is nowhere afterwards.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import TejenteWeb.Test.ImportHelpers
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Exports.Application.{Prepare, Remove, Request, Status}
  alias Tejente.Knowledge.Exports.Infrastructure.EctoExportStore
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.ProtectedPackage
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.AuthHelpers

  @endpoint TejenteWeb.Endpoint
  @password "zorro pardo de la contraseña"

  setup_all do
    real_connections()
    exports!("password")
    use_disk_vault()
    server = start_server()
    world = source_network(server.port)
    %{world: world}
  end

  setup %{world: world} do
    d = Composition.scheduled_deps(world.network)

    for %{id: id} <- EctoExportStore.list(d.scope),
        do: {:ok, _} = Remove.run(d, world.admin.actor, id)

    %{d: d}
  end

  defp download(network, user, id) do
    conn = init_test_session(build_conn(), %{"user_token" => user.token})
    get(conn, "/n/#{network}/exports/#{id}/download")
  end

  # a text of the password, or of what it derives, in any column of any table
  defp in_database(text) do
    tables =
      rows("""
      SELECT format('%I.%I', table_schema, table_name) FROM information_schema.tables
      WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ('pg_catalog', 'information_schema')
      """)

    assert length(tables) > 40

    for [table] <- tables,
        # the search is not logged, as it names what is looked for
        %{rows: [[n]]} =
          Repo.query!(
            "SELECT count(*) FROM #{table} AS t WHERE position($1 in t::text) > 0",
            [text],
            log: false
          ),
        n > 0,
        do: table
  end

  defp unzips?(bytes) do
    path = Path.join(System.tmp_dir!(), "unzip-#{System.unique_integer([:positive])}.zip")
    File.write!(path, bytes)
    on_exit(fn -> File.rm(path) end)

    case System.find_executable("unzip") do
      nil -> match?(<<"PK", 3, 4, _::binary>>, bytes)
      unzip -> match?({_, 0}, System.cmd(unzip, ["-tq", path], stderr_to_stdout: true))
    end
  end

  test "NX19 without a password the file is a zip any tool opens", %{world: world, d: d} do
    {:ok, %{id: id, protected?: false}} = Request.run(d, world.admin.actor)
    :ok = Prepare.run(d, id)
    conn = download(world.network, world.admin, id)

    assert unzips?(conn.resp_body)
    assert [disposition] = Plug.Conn.get_resp_header(conn, "content-disposition")
    assert disposition =~ ".zip"
  end

  test "NX20 with a password it is a file of its own, which holds the same package", %{
    world: world,
    d: d
  } do
    {:ok, %{id: id, protected?: true}} = Request.run(d, world.admin.actor, @password)
    assert [%{protection: %{"key" => _}}] = EctoExportStore.list(d.scope)
    :ok = Prepare.run(d, id)

    {:ok, [%{state: :ready, size: size, protected?: true}]} = Status.run(d, world.admin.actor)
    conn = download(world.network, world.admin, id)
    assert [disposition] = Plug.Conn.get_resp_header(conn, "content-disposition")
    assert disposition =~ ".tejente"
    assert byte_size(conn.resp_body) == size
    assert <<"TJNP", _::binary>> = conn.resp_body
    refute unzips?(conn.resp_body)

    head = binary_part(conn.resp_body, 0, ProtectedPackage.header_bytes())
    {:ok, lock} = ProtectedPackage.unlock(head, @password, "t")
    target = Path.join(System.tmp_dir!(), "open-#{System.unique_integer([:positive])}.zip")
    on_exit(fn -> File.rm(target) end)
    :ok = ProtectedPackage.unprotect(lock, "t", [conn.resp_body], target)

    assert [%{"id" => network}] = lines(opened!(File.read!(target)), "networks.networks")
    assert network == world.network
  end

  test "NX21 the password is in no table, no log and no address, and its key is gone with the job",
       %{world: world} do
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      capture_log([level: :debug], fn ->
        conn =
          build_conn()
          |> init_test_session(%{"user_token" => world.admin.token})
          |> Plug.Conn.put_req_header("accept-language", "en")

        {:ok, view, _} = live(conn, "/n/#{world.network}/settings/export")

        view
        |> form("#export-form",
          export: %{password: @password, password_confirmation: @password}
        )
        |> render_submit()

        assert render(view) =~ "with a password"
        d = Composition.scheduled_deps(world.network)

        [%{id: id, protection: %{"key" => sealed, "salt" => salt}}] =
          EctoExportStore.list(d.scope)

        assert in_database(@password) == []
        :ok = Prepare.run(d, id)
        assert download(world.network, world.admin, id).status == 200

        assert in_database(@password) == []
        assert in_database(sealed) == []
        master = :crypto.pbkdf2_hmac(:sha256, @password, Base.decode64!(salt), 1_000, 32)
        assert in_database(Base.encode64(master)) == []
        assert in_database(Base.encode16(master, case: :lower)) == []
        Process.put(:sealed, sealed)
      end)

    assert log =~ "HANDLE EVENT"
    assert log =~ "[FILTERED]"
    refute log =~ @password
    refute log =~ "zorro"
    refute log =~ Process.get(:sealed)
  end

  test "NX21 an export that fails or is removed keeps no key", %{world: world, d: d} do
    {:ok, %{id: id}} = Request.run(d, world.admin.actor, @password)
    {:ok, _} = Remove.run(d, world.admin.actor, id)

    assert rows("SELECT count(*) FROM knowledge.network_exports WHERE protection ? 'key'") ==
             [[0]]

    {:ok, %{id: id}} = Request.run(d, world.admin.actor, @password)
    {:ok, _} = EctoExportStore.claim(d.scope, id, "server", 600)
    true = EctoExportStore.fail(d.scope, id, "server", "failed", nil, DateTime.utc_now())
    assert [%{state: :failed, protection: protection}] = EctoExportStore.list(d.scope)
    refute Map.has_key?(protection, "key")
  end

  test "NX21 a key that cannot be opened fails the export, which is never left open", %{
    world: world,
    d: d
  } do
    {:ok, %{id: id}} = Request.run(d, world.admin.actor, @password)
    previous = Application.fetch_env!(:tejente_knowledge, :event_secret_key)
    other = Base.encode64(:crypto.strong_rand_bytes(32))
    Application.put_env(:tejente_knowledge, :event_secret_key, other)
    on_exit(fn -> Application.put_env(:tejente_knowledge, :event_secret_key, previous) end)

    capture_log(fn -> :ok = Prepare.run(d, id) end)
    Application.put_env(:tejente_knowledge, :event_secret_key, previous)

    assert [%{state: :failed, failure: "protection_lost", ref: nil}] =
             EctoExportStore.list(d.scope)
  end

  test "NX22 one asked with a password while another is prepared is refused", %{
    world: world,
    d: d
  } do
    {:ok, %{id: id, protected?: false}} = Request.run(d, world.admin.actor)

    assert {:error, %{code: :password_in_progress}} =
             Request.run(d, world.admin.actor, @password)

    assert {:ok, %{id: ^id, protected?: false}} = Request.run(d, world.admin.actor)

    assert {:error, %{code: :password_too_short}} = Request.run(d, world.admin.actor, "short")

    stranger = AuthHelpers.create_user()
    assert {:error, %{code: :forbidden}} = Request.run(d, stranger.actor, @password)
    assert %Scope{} = d.scope
  end
end
