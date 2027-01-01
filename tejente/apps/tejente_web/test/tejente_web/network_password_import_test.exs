defmodule TejenteWeb.NetworkPasswordImportTest do
  # Importing a protected package (SPRINT-183, ADR-160): recognised from its first bytes, opened with its
  # password before the rest is sent, by the doors of the script with its headers, and nothing left of a wrong
  # password, a cut file or a changed byte. On Postgres and the disk vault; real connections.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Phoenix.ConnTest
  import Plug.Conn
  import TejenteWeb.Test.ImportHelpers
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Exports.Application.{Prepare, Remove, Request, Status}
  alias Tejente.Knowledge.Shared.Infrastructure.{ProtectedPackage, Repo}
  alias Tejente.Networks.Networks.Application.Imports
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias TejenteWeb.{Composition, NetworkImports}
  alias TejenteWeb.Test.{AuthHelpers, BrowserUpload}

  @endpoint TejenteWeb.Endpoint
  @base "/admin/networks/imports"
  @password "nutria gris de la contraseña"

  setup_all do
    real_connections()
    exports!("protected-import")
    vault = use_disk_vault()
    server = start_server()
    world = source_network(server.port)

    d = Composition.scheduled_deps(world.network)
    {:ok, exports} = Status.run(d, world.admin.actor)
    for %{id: id} <- exports, do: {:ok, _} = Remove.run(d, world.admin.actor, id)
    {:ok, %{id: id}} = Request.run(d, world.admin.actor, @password)
    :ok = Prepare.run(d, id)

    conn = init_test_session(build_conn(), %{"user_token" => world.admin.token})
    sealed = get(conn, "/n/#{world.network}/exports/#{id}/download").resp_body

    %{world: world, vault: vault, sealed: sealed}
  end

  setup do
    instance = AuthHelpers.create_user(["instance_admin"])
    copy = unique("opened")

    conn =
      build_conn()
      |> init_test_session(%{"user_token" => instance.token})
      |> put_req_header("accept-language", "en")

    %{instance: instance, copy: copy, page: BrowserUpload.open(conn, "/admin/networks/import")}
  end

  defp fetch(page, method, path, body \\ nil),
    do: BrowserUpload.fetch(page, method, @base <> path, body)

  defp create(page, bytes) do
    fetch(page, :post, "", %{
      "request_id" => unique("req"),
      "size" => byte_size(bytes),
      "email" => email()
    })
    |> json_response(200)
  end

  defp put_part(page, id, number, bytes) do
    offset = (number - 1) * NetworkImport.part_size()
    size = min(NetworkImport.part_size(), byte_size(bytes) - offset)
    fetch(page, :put, "/#{id}/parts/#{number}", binary_part(bytes, offset, size))
  end

  defp unlock(page, id, password),
    do: fetch(page, :post, "/#{id}/unlock", %{"password" => password})

  defp submit(page, id, copy),
    do: fetch(page, :post, "/#{id}/submit", %{"email" => email(), "network_id" => copy})

  defp job_row(id),
    do:
      rows(
        "SELECT state, failure, protection, upload_removed FROM networks.network_imports " <>
          "WHERE id = $1",
        [id]
      )

  # the whole way of one file, up to the end of the import
  defp import_file(ctx, bytes, password \\ @password) do
    %{"id" => id, "parts" => parts} = create(ctx.page, bytes)
    assert %{"locked" => true} = put_part(ctx.page, id, 1, bytes) |> json_response(200)
    assert unlock(ctx.page, id, password).status == 200
    for number <- 2..parts//1, do: assert(put_part(ctx.page, id, number, bytes).status == 204)
    assert submit(ctx.page, id, ctx.copy) |> json_response(200)
    run()
    job!(ctx.instance.actor, %{id: id})
  end

  test "NI24 the first part says it has a password, and it is opened before anything else is sent",
       ctx do
    # two parts, of which only the first is sent: what it holds does not matter here
    big = :binary.copy("x", NetworkImport.part_size() + 1_000)
    sealed = protected(big)

    %{"id" => id, "parts" => 2, "locked" => false} = create(ctx.page, sealed)
    assert %{"locked" => true} = put_part(ctx.page, id, 1, sealed) |> json_response(200)

    assert %{"locked" => true, "received" => [1]} =
             fetch(ctx.page, :get, "/#{id}") |> json_response(200)

    assert %{"field" => "password", "error" => error} =
             unlock(ctx.page, id, "not the password at all") |> json_response(422)

    assert error =~ "does not open"

    # the same upload takes another try: nothing is sent again
    assert unlock(ctx.page, id, @password).status == 200

    assert %{"locked" => false, "received" => [1]} =
             fetch(ctx.page, :get, "/#{id}") |> json_response(200)

    # a part sent again asks for nothing
    assert put_part(ctx.page, id, 1, sealed).status == 204
  end

  # sealed with the password by the adapter, as an export is
  defp protected(content) do
    {:ok, lock} = ProtectedPackage.lock(@password, "t")
    dir = Path.join(System.tmp_dir!(), unique("seal"))
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    File.write!(Path.join(dir, "in"), content)
    :ok = ProtectedPackage.protect(lock, "t", Path.join(dir, "in"), Path.join(dir, "out"))
    File.read!(Path.join(dir, "out"))
  end

  test "NI24 it is not handed over without its password", ctx do
    %{"id" => id} = create(ctx.page, ctx.sealed)
    assert put_part(ctx.page, id, 1, ctx.sealed).status == 200

    assert %{"field" => "password", "error" => error} =
             submit(ctx.page, id, ctx.copy) |> json_response(422)

    assert error =~ "has a password"

    assert NetworkImports.submit(ctx.instance.actor, id, %{email: email()}) ==
             {:error, :password_required}
  end

  test "NI24 a protected export is imported with its password, and its key is gone", ctx do
    job = import_file(ctx, ctx.sealed)
    assert {job.state, job.failure, job.detail} == {:done, nil, nil}

    assert rows("SELECT count(*) FROM knowledge.documents WHERE network_id = $1", [ctx.copy]) ==
             [[1]]

    assert rows("SELECT name FROM networks.networks WHERE id = $1", [ctx.copy]) ==
             [[ctx.world.network]]

    assert [["done", nil, %{"attempts" => 0} = protection, true]] = job_row(job.id)
    refute Map.has_key?(protection, "lock")
  end

  test "NI24 a plain package asks for no password", ctx do
    plain = ctx.world.package
    %{"id" => id} = create(ctx.page, plain)
    assert put_part(ctx.page, id, 1, plain).status == 204
    assert %{"locked" => false} = fetch(ctx.page, :get, "/#{id}") |> json_response(200)
    assert %{"field" => "password"} = unlock(ctx.page, id, @password) |> json_response(422)
    assert submit(ctx.page, id, ctx.copy) |> json_response(200)
    run()
    assert job!(ctx.instance.actor, %{id: id}).state == :done
  end

  test "NI25 the tries are counted in the database and at the limit the file is removed", ctx do
    %{"id" => id} = create(ctx.page, ctx.sealed)
    put_part(ctx.page, id, 1, ctx.sealed)

    for attempt <- 1..9 do
      assert %{"field" => "password"} =
               unlock(ctx.page, id, "wrong #{attempt}") |> json_response(422)

      assert [["uploading", nil, %{"attempts" => ^attempt}, false]] = job_row(id)
    end

    # nothing is derived for what is no password at all, and it costs no try
    assert %{"field" => "password"} = unlock(ctx.page, id, "") |> json_response(422)
    assert [[_, _, %{"attempts" => 9}, _]] = job_row(id)

    assert %{"field" => "file", "error" => error} =
             unlock(ctx.page, id, "wrong 10") |> json_response(422)

    assert error =~ "removed"
    assert [["failed", "password_attempts", %{"attempts" => 10}, _]] = job_row(id)

    assert Path.wildcard(Path.join([ctx.vault, "_upload_" <> id, "**"]), match_dot: true)
           |> Enum.filter(&File.regular?/1) == []

    assert unlock(ctx.page, id, @password).status == 409
    run()
    assert [["failed", "password_attempts", _, true]] = job_row(id)
    assert_nothing_left(ctx.copy, ctx.vault)
  end

  defp other_account do
    other = AuthHelpers.create_user(["instance_admin"])

    conn =
      build_conn()
      |> init_test_session(%{"user_token" => other.token})
      |> put_req_header("accept-language", "en")

    %{actor: other.actor, page: BrowserUpload.open(conn, "/admin/networks/import")}
  end

  test "NI27 only the account that began a protected upload opens it and hands it over", ctx do
    other = other_account()
    %{"id" => id} = create(ctx.page, ctx.sealed)
    put_part(ctx.page, id, 1, ctx.sealed)

    # locked: another account neither tries a password nor spends one of the tries
    assert %{"field" => "file", "error" => error} =
             unlock(other.page, id, @password) |> json_response(403)

    assert error =~ "upload the file again"
    assert submit(other.page, id, ctx.copy).status == 403

    # opened by who began it: the other still hands nothing over, with any e-mail of theirs
    assert unlock(ctx.page, id, @password).status == 200
    assert unlock(other.page, id, @password).status == 403
    assert submit(other.page, id, ctx.copy).status == 403

    assert NetworkImports.submit(other.actor, id, %{email: email()}) == {:error, :not_requester}

    # nor by the use cases, which the web is not alone to call
    assert Imports.submit(%{actor: other.actor, id: id, email: email(), platform?: false}) ==
             {:error, :not_requester}

    assert Imports.attempt(%{actor: other.actor, id: id}) == {:error, :not_requester}
    assert Imports.unlock(%{actor: other.actor, id: id, lock: %{}}) == {:error, :not_requester}
    assert Imports.give_up(%{actor: other.actor, id: id}) == {:error, :not_requester}
    assert [["uploading", nil, %{"attempts" => 0}, false]] = job_row(id)

    assert submit(ctx.page, id, ctx.copy) |> json_response(200)
    {:ok, _} = NetworkImports.cancel(other.actor, id)
    assert [["cancelled", _, _, _]] = job_row(id)
  end

  test "NI27 the atomic hand over refuses a protected file that has no key yet", ctx do
    %{"id" => id} = create(ctx.page, ctx.sealed)

    input = %{
      actor: ctx.instance.actor,
      id: id,
      email: email(),
      platform?: false,
      protected?: true
    }

    assert Imports.submit(input) == {:error, :password_required}

    assert Imports.submit(%{input | actor: other_account().actor}) == {:error, :not_requester}
  end

  test "NI27 a plain upload may still be handed over by another instance account", ctx do
    other = other_account()
    %{"id" => id} = create(ctx.page, ctx.world.package)
    assert put_part(ctx.page, id, 1, ctx.world.package).status == 204
    assert submit(other.page, id, ctx.copy) |> json_response(200)
    {:ok, _} = NetworkImports.cancel(ctx.instance.actor, id)
  end

  test "NI25 a job left at the last try, as by a server that died, is ended by the next", ctx do
    %{"id" => id} = create(ctx.page, ctx.sealed)
    put_part(ctx.page, id, 1, ctx.sealed)

    Repo.query!(
      "UPDATE networks.network_imports SET protection = '{\"attempts\": 10}' WHERE id = $1",
      [id]
    )

    assert %{"field" => "file", "error" => error} =
             unlock(ctx.page, id, @password) |> json_response(422)

    assert error =~ "removed"
    assert [["failed", "password_attempts", _, _]] = job_row(id)
  end

  test "NI25 tries at once never leave the job waiting", ctx do
    %{"id" => id} = create(ctx.page, ctx.sealed)
    put_part(ctx.page, id, 1, ctx.sealed)

    1..14
    |> Task.async_stream(&NetworkImports.unlock(ctx.instance.actor, id, "wrong number #{&1}"),
      max_concurrency: 14,
      timeout: 60_000
    )
    |> Enum.each(fn {:ok, answer} -> assert {:error, _} = answer end)

    assert [["failed", "password_attempts", %{"attempts" => 10}, _]] = job_row(id)
  end

  test "NI25 a cancelled one keeps no key", ctx do
    %{"id" => id} = create(ctx.page, ctx.sealed)
    put_part(ctx.page, id, 1, ctx.sealed)
    assert unlock(ctx.page, id, @password).status == 200
    assert [[_, _, %{"lock" => %{"key" => _}}, _]] = job_row(id)

    {:ok, _} = NetworkImports.cancel(ctx.instance.actor, id)
    assert [["cancelled", _, protection, _]] = job_row(id)
    refute Map.has_key?(protection, "lock")
  end

  test "NI26 a wrong password, a cut file and a changed byte leave nothing", ctx do
    size = byte_size(ctx.sealed)
    <<start::binary-size(100), byte, rest::binary>> = ctx.sealed

    for bytes <- [
          binary_part(ctx.sealed, 0, size - 5),
          binary_part(ctx.sealed, 0, 78),
          start <> <<Bitwise.bxor(byte, 1)>> <> rest,
          ctx.sealed <> "x"
        ] do
      job = import_file(%{ctx | copy: unique("damaged")}, bytes)
      assert {job.state, job.failure} == {:failed, "damaged_file"}
    end

    assert_nothing_left(ctx.copy, ctx.vault)

    assert rows("SELECT count(*) FROM networks.networks WHERE id LIKE 'damaged%'") == [[0]]

    assert rows("SELECT count(*) FROM knowledge.network_status WHERE network_id LIKE 'damaged%'") ==
             [[0]]

    %{"id" => id} = create(ctx.page, ctx.sealed)
    put_part(ctx.page, id, 1, ctx.sealed)
    assert unlock(ctx.page, id, "not this one either").status == 422
    assert submit(ctx.page, id, ctx.copy).status == 422
    assert_nothing_left(ctx.copy, ctx.vault)
  end

  test "NI26 a file sealed in a way this instance does not take says so, before any try", ctx do
    <<magic::binary-4, _, rest::binary>> = ctx.sealed
    bytes = magic <> <<9>> <> rest
    %{"id" => id} = create(ctx.page, bytes)
    assert put_part(ctx.page, id, 1, bytes).status == 200

    assert %{"field" => "file", "error" => error} =
             unlock(ctx.page, id, @password) |> json_response(422)

    assert error =~ "does not take"
    assert [[_, _, %{"attempts" => 0}, _]] = job_row(id) |> with_attempts()
  end

  defp with_attempts([[a, b, protection, d]]),
    do: [[a, b, Map.put_new(protection || %{}, "attempts", 0), d]]

  test "NI25 a key that cannot be opened fails it and leaves nothing", ctx do
    %{"id" => id} = create(ctx.page, ctx.sealed)
    put_part(ctx.page, id, 1, ctx.sealed)
    assert unlock(ctx.page, id, @password).status == 200
    assert submit(ctx.page, id, ctx.copy).status == 200

    previous = Application.fetch_env!(:tejente_knowledge, :event_secret_key)

    Application.put_env(
      :tejente_knowledge,
      :event_secret_key,
      Base.encode64(:crypto.strong_rand_bytes(32))
    )

    on_exit(fn -> Application.put_env(:tejente_knowledge, :event_secret_key, previous) end)
    run()
    Application.put_env(:tejente_knowledge, :event_secret_key, previous)

    assert job!(ctx.instance.actor, %{id: id}).failure == "password_required"
    assert_nothing_left(ctx.copy, ctx.vault)
  end

  test "NI25 the password is in no table nor log, and no key outlives the job", ctx do
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      capture_log([level: :debug], fn ->
        job = import_file(ctx, ctx.sealed)
        assert job.state == :done
      end)

    assert log =~ "[FILTERED]"
    refute log =~ "nutria"

    tables =
      rows("""
      SELECT format('%I.%I', table_schema, table_name) FROM information_schema.tables
      WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ('pg_catalog', 'information_schema')
      """)

    for [table] <- tables do
      %{rows: [[n]]} =
        Repo.query!(
          "SELECT count(*) FROM #{table} AS t WHERE position($1 in t::text) > 0",
          [@password],
          log: false
        )

      assert {table, n} == {table, 0}
    end

    assert rows(
             "SELECT count(*) FROM networks.network_imports " <>
               "WHERE state NOT IN ('uploading', 'queued', 'running') AND protection ? 'lock'"
           ) == [[0]]
  end
end
