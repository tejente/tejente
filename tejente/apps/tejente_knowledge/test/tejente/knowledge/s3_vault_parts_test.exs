defmodule Tejente.Knowledge.S3VaultPartsTest do
  # AD9: the parts of uploads with the vault on S3. A stub stands in for the server, so these run everywhere;
  # that a real server takes the same requests is the shared suite's (`vault_suite_test.exs`).
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    EctoNetworkData,
    EctoUnitOfWork,
    EctoUploadClaims,
    Repo,
    S3,
    S3Vault
  }

  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.{Parts, Records, Scratch}
  alias Tejente.Knowledge.Test.{S3Server, S3Stub, VaultSuite}

  setup do
    {:ok, _} = Application.ensure_all_started(:inets)
    stub = S3Stub.start()
    scratch = Path.join(System.tmp_dir!(), "parts-#{System.unique_integer([:positive])}")
    S3Server.configure!(stub.config)

    Application.put_env(:tejente_knowledge, S3Vault, s3: stub.config, scratch: scratch)
    # AD9: no directory of the disk vault is needed for parts
    Application.put_env(:tejente_knowledge, DiskVault, key: :binary.copy(<<9>>, 32))
    on_exit(fn -> File.rm_rf!(scratch) end)

    %{stub: stub, scope: Scope.new("acme"), scratch: scratch, upload: VaultSuite.upload()}
  end

  defp stage(scope, upload, number, content),
    do: VaultSuite.stage(S3Vault, scope, upload, number, [content])

  defp read(scope, upload, number),
    do: S3Vault.stage_stream(scope, upload, number) |> Enum.join()

  defp count(table) do
    %{rows: [[count]]} = Repo.query!("SELECT count(*) FROM knowledge.#{table}", [])
    count
  end

  defp raw(stub, key) do
    {:ok, _, _, body} = S3.get(stub.config, key)
    body
  end

  defp scratch_files(scratch) do
    case File.ls(scratch) do
      {:ok, names} -> names
      _ -> []
    end
  end

  # what is queued is removed at once, whatever its time
  defp remove_all, do: S3Vault.remove_pending(DateTime.add(DateTime.utc_now(), 86_400))

  defp big, do: :binary.copy("the secret clause of the contract. ", 200_000)

  test "AD9 a raw part in the bucket holds no plaintext, and no local file is left", ctx do
    content = big()
    :ok = stage(ctx.scope, ctx.upload, 1, content)

    assert [key] = S3Stub.objects(ctx.stub)
    assert String.starts_with?(key, "acme/")
    refute raw(ctx.stub, key) =~ "secret clause"
    assert scratch_files(ctx.scratch) == []
    assert read(ctx.scope, ctx.upload, 1) == content
    assert count("vault_deletions") == 0
  end

  test "AD9 the temporary file of a part is encrypted while the part is received", ctx do
    {:ok, handle} = S3Vault.stage_open(ctx.scope, ctx.upload, 1)
    {:ok, handle} = S3Vault.stage_write(handle, big())

    assert [name] = scratch_files(ctx.scratch)
    path = Path.join(ctx.scratch, name)
    refute File.read!(path) =~ "secret clause"
    assert Bitwise.band(File.stat!(path).mode, 0o077) == 0

    :ok = S3Vault.stage_abort(handle)
    assert scratch_files(ctx.scratch) == []
    assert S3Stub.objects(ctx.stub) == []
  end

  test "AD9 the temporary file goes when the process that receives the part dies", ctx do
    parent = self()

    pid =
      spawn(fn ->
        {:ok, handle} = S3Vault.stage_open(ctx.scope, ctx.upload, 1)
        {:ok, _} = S3Vault.stage_write(handle, big())
        send(parent, :written)
        Process.sleep(:infinity)
      end)

    assert_receive :written, 5_000
    assert [_] = scratch_files(ctx.scratch)
    Process.exit(pid, :kill)

    assert Enum.any?(1..100, fn _ ->
             Process.sleep(10)
             scratch_files(ctx.scratch) == []
           end)
  end

  test "AD9 a part sent again is another object under another key, and the old one is removed later",
       ctx do
    :ok = stage(ctx.scope, ctx.upload, 1, "the same bytes")
    [first] = S3Stub.objects(ctx.stub)
    one = raw(ctx.stub, first)

    :ok = stage(ctx.scope, ctx.upload, 1, "the same bytes")
    [second] = S3Stub.objects(ctx.stub) -- [first]
    assert raw(ctx.stub, second) != one
    assert count("vault_parts") == 1

    # a reader of the old version is not cut at once
    :ok = S3Vault.remove_pending()
    assert first in S3Stub.objects(ctx.stub)
    :ok = remove_all()
    assert S3Stub.objects(ctx.stub) == [second]
    assert read(ctx.scope, ctx.upload, 1) == "the same bytes"
  end

  test "AD9 an S3 that fails keeps the part already received, and leaves no local file", ctx do
    :ok = stage(ctx.scope, ctx.upload, 1, "kept")

    for {status, reason} <- [{500, {:s3, 500, "InternalError"}}, {507, :no_space}] do
      S3Stub.fail(ctx.stub, fn method, _ -> if method == "PUT", do: status end)
      {:ok, handle} = S3Vault.stage_open(ctx.scope, ctx.upload, 1)
      {:ok, handle} = S3Vault.stage_write(handle, "new one")
      assert S3Vault.stage_close(handle) == {:error, reason}
      assert scratch_files(ctx.scratch) == []
    end

    S3Stub.fail(ctx.stub, fn _, _ -> nil end)
    assert read(ctx.scope, ctx.upload, 1) == "kept"
    :ok = remove_all()
    assert length(S3Stub.objects(ctx.stub)) == 1
  end

  test "AD9 a part that cannot be fetched is unavailable, and one that is altered cannot be opened",
       ctx do
    content = big()
    :ok = stage(ctx.scope, ctx.upload, 1, content)
    [key] = S3Stub.objects(ctx.stub)
    good = raw(ctx.stub, key)

    S3Stub.fail(ctx.stub, fn method, _ -> if method == "GET", do: 500 end)

    assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/part 1 is unavailable/, fn ->
      read(ctx.scope, ctx.upload, 1)
    end

    S3Stub.fail(ctx.stub, fn _, _ -> nil end)

    for altered <- [
          binary_part(good, 0, byte_size(good) - 100),
          good <> "more",
          flip(good, 100)
        ] do
      :ok = S3.put(ctx.stub.config, key, altered)

      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError,
                   ~r/part 1 cannot be opened/,
                   fn ->
                     read(ctx.scope, ctx.upload, 1)
                   end
    end

    :ok = S3.delete(ctx.stub.config, key)

    assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError,
                 ~r/part 1 cannot be opened/,
                 fn ->
                   read(ctx.scope, ctx.upload, 1)
                 end

    assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError,
                 ~r/part 2 cannot be opened/,
                 fn ->
                   read(ctx.scope, ctx.upload, 2)
                 end
  end

  defp age(upload, seconds) do
    Repo.query!(
      "UPDATE knowledge.vault_uploads SET touched_at = touched_at - make_interval(secs => $2) " <>
        "WHERE upload = $1",
      [upload, seconds * 1.0]
    )
  end

  test "AD9 the sweep removes abandoned parts from the bucket and leaves the recent ones", ctx do
    recent = VaultSuite.upload()
    :ok = stage(ctx.scope, ctx.upload, 1, "old")
    :ok = stage(ctx.scope, recent, 1, "new")
    age(ctx.upload, 10_000)

    assert S3Vault.stage_sweep(ctx.scope, DateTime.add(DateTime.utc_now(), -7800)) == [ctx.upload]
    assert S3Vault.stage_parts(ctx.scope, ctx.upload) == %{}
    :ok = remove_all()
    assert [_] = S3Stub.objects(ctx.stub)
    assert read(ctx.scope, recent, 1) == "new"
  end

  test "AD9 the age of an upload is taken from the database, not from the clock of the node",
       ctx do
    :ok = stage(ctx.scope, ctx.upload, 1, "x")

    %{rows: [[seconds]]} =
      Repo.query!(
        "SELECT extract(epoch FROM clock_timestamp() - touched_at)::float FROM knowledge.vault_uploads"
      )

    assert seconds >= 0 and seconds < 60
  end

  test "AD9 the sweep keeps an upload being completed, and takes it once the claim is over",
       ctx do
    :ok = stage(ctx.scope, ctx.upload, 1, "x")
    age(ctx.upload, 10_000)
    assert EctoUploadClaims.acquire(ctx.scope, ctx.upload, "holder", 60)

    assert S3Vault.stage_sweep(ctx.scope, DateTime.add(DateTime.utc_now(), -7800)) == []
    :ok = EctoUploadClaims.release(ctx.scope, ctx.upload, "holder")

    assert S3Vault.stage_sweep(ctx.scope, DateTime.add(DateTime.utc_now(), -7800)) == [ctx.upload]
  end

  test "AD9 an upload being written is recent, however old its parts are", ctx do
    :ok = stage(ctx.scope, ctx.upload, 1, "x")
    age(ctx.upload, 10_000)

    {:ok, handle} = S3Vault.stage_open(ctx.scope, ctx.upload, 2)
    assert S3Vault.stage_sweep(ctx.scope, DateTime.add(DateTime.utc_now(), -7800)) == []

    # and a part that takes long to arrive says so while it arrives
    age(ctx.upload, 10_000)
    {:ok, handle} = S3Vault.stage_write(%{handle | touched: handle.touched - 60_000}, "y")
    assert S3Vault.stage_sweep(ctx.scope, DateTime.add(DateTime.utc_now(), -7800)) == []
    {:ok, _} = S3Vault.stage_close(handle)
    assert S3Vault.stage_parts(ctx.scope, ctx.upload) == %{1 => 1, 2 => 1}
  end

  test "AD9 a pass of the sweep is bounded", ctx do
    for _ <- 1..105 do
      Repo.query!(
        "INSERT INTO knowledge.vault_uploads (network_id, upload, touched_at) VALUES ('acme', $1, now() - interval '1 day')",
        [VaultSuite.upload()]
      )
    end

    cutoff = DateTime.add(DateTime.utc_now(), -7800)
    assert length(S3Vault.stage_sweep(ctx.scope, cutoff)) == 100
    assert length(S3Vault.stage_sweep(ctx.scope, cutoff)) == 5
  end

  test "AD9 a retired document takes the parts of the uploads bound to it", ctx do
    other = VaultSuite.upload()
    :ok = stage(ctx.scope, ctx.upload, 1, "bound")
    :ok = stage(ctx.scope, other, 1, "not bound")
    :ok = S3Vault.stage_bind(ctx.scope, ctx.upload, "document_1")

    # database work only: a rollback of the retirement keeps them
    assert_raise RuntimeError, fn ->
      EctoUnitOfWork.in_areas(ctx.scope, [], fn _ ->
        :ok = S3Vault.stage_drop_document(ctx.scope, "document_1")
        raise "rolled back"
      end)
    end

    assert S3Vault.stage_parts(ctx.scope, ctx.upload) == %{1 => 5}
    :ok = S3Vault.stage_drop_document(ctx.scope, "document_1")
    assert S3Vault.stage_parts(ctx.scope, ctx.upload) == %{}
    :ok = remove_all()
    assert [_] = S3Stub.objects(ctx.stub)
  end

  test "AD9 a purged network has its parts removed from the bucket", ctx do
    :ok = stage(ctx.scope, ctx.upload, 1, "a")
    :ok = stage(Scope.new("globex"), ctx.upload, 1, "b")
    :ok = S3Vault.purge(ctx.scope)
    :ok = remove_all()

    assert [key] = S3Stub.objects(ctx.stub)
    assert String.starts_with?(key, "globex/")
    assert count("vault_parts") == 1
  end

  test "AD9 a part whose upload the job gave up on is not recorded", ctx do
    {:ok, handle} = S3Vault.stage_open(ctx.scope, ctx.upload, 1)
    {:ok, handle} = S3Vault.stage_write(handle, "x")

    S3Stub.fail(ctx.stub, fn method, _ ->
      if method == "PUT" do
        Repo.query!("UPDATE knowledge.vault_deletions SET state = 'delete'", [])
        nil
      end
    end)

    assert S3Vault.stage_close(handle) == {:error, :upload_expired}
    assert count("vault_parts") == 0
    S3Stub.fail(ctx.stub, fn _, _ -> nil end)
    :ok = remove_all()
    assert S3Stub.objects(ctx.stub) == []
  end

  test "AD9 S3 is not called for a part inside a unit of work", ctx do
    {:ok, handle} = S3Vault.stage_open(ctx.scope, ctx.upload, 1)
    {:ok, handle} = S3Vault.stage_write(handle, "x")

    assert_raise ArgumentError, ~r/unit of work/, fn ->
      EctoUnitOfWork.in_areas(ctx.scope, [], fn _ -> S3Vault.stage_close(handle) end)
    end

    assert S3Stub.log(ctx.stub) == []
    assert scratch_files(ctx.scratch) == []
  end

  # -- what runs at the same time -----------------------------------------------------

  # an object in the bucket, announced as the vault announces it
  defp sent(ctx, scope) do
    key = "#{scope.network_id}/#{System.unique_integer([:positive])}"
    :ok = Records.start_upload(scope, key, DateTime.add(DateTime.utc_now(), 3600))
    :ok = S3.put(ctx.stub.config, key, "sealed")
    %{object_key: key, salt: <<1>>, size: 6}
  end

  # commits part `number` in a transaction that stays open until `:go`
  defp held_commit(ctx, number) do
    part = sent(ctx, ctx.scope)
    me = self()

    task =
      Task.async(fn ->
        Repo.transaction(fn ->
          :ok = Parts.commit(ctx.scope, ctx.upload, number, part)
          send(me, :committing)
          receive(do: (:go -> :ok))
        end)
      end)

    assert_receive :committing, 5_000
    task
  end

  defp waiting_for_a_lock? do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity " <>
          "WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    count > 0
  end

  # runs `fun` while the commit is held, lets the commit go once `fun` waits for it (or is over)
  defp against(held, fun) do
    other = Task.async(fun)

    assert Enum.any?(1..500, fn _ ->
             Process.sleep(10)
             not Process.alive?(other.pid) or waiting_for_a_lock?()
           end)

    send(held.pid, :go)
    assert {:ok, :ok} = Task.await(held, 15_000)
    Task.await(other, 15_000)
  end

  defp nothing_left(ctx) do
    :ok = remove_all()
    assert count("vault_parts") == 0
    assert count("vault_uploads") == 0
    assert count("vault_deletions") == 0
    assert S3Stub.objects(ctx.stub) == []
  end

  # one byte changed, always: writing a fixed one over it leaves it as it was one time in 256
  defp flip(raw, at) do
    <<head::binary-size(^at), byte, rest::binary>> = raw
    head <> <<Bitwise.bxor(byte, 1)>> <> rest
  end

  defp first_part(ctx) do
    :ok = stage(ctx.scope, ctx.upload, 1, "one")
    :ok = S3Vault.stage_bind(ctx.scope, ctx.upload, "document_1")
  end

  test "AD9 a part committed while its document is retired goes too", ctx do
    first_part(ctx)
    held = held_commit(ctx, 2)
    :ok = against(held, fn -> S3Vault.stage_drop_document(ctx.scope, "document_1") end)
    nothing_left(ctx)
  end

  test "AD9 a part committed while a completion drops the upload goes too", ctx do
    first_part(ctx)
    held = held_commit(ctx, 2)
    :ok = against(held, fn -> S3Vault.stage_drop(ctx.scope, ctx.upload) end)
    nothing_left(ctx)
  end

  test "AD9 a part committed while the network is deleted goes too", ctx do
    first_part(ctx)
    held = held_commit(ctx, 2)
    :ok = against(held, fn -> EctoNetworkData.purge(ctx.scope) end)
    nothing_left(ctx)
  end

  test "AD9 the first part of an upload committed while the network is deleted goes too", ctx do
    held = held_commit(ctx, 1)
    :ok = against(held, fn -> EctoNetworkData.purge(ctx.scope) end)
    nothing_left(ctx)
  end

  test "AD9 a part replaced while the network is deleted: no deadlock and nothing left", ctx do
    first_part(ctx)
    held = held_commit(ctx, 1)
    :ok = against(held, fn -> EctoNetworkData.purge(ctx.scope) end)
    nothing_left(ctx)
  end

  test "AD9 a document with an unfinished new version retired while its network is deleted: no deadlock",
       ctx do
    {:ok, %{ref: ref}} = S3Vault.put(ctx.scope, "version one", VaultSuite.meta(%{}))
    first_part(ctx)
    me = self()

    # as `CustodyEnd.retire`: the parts first, then the file, in one unit of work
    retirement =
      Task.async(fn ->
        EctoUnitOfWork.in_areas(ctx.scope, [], fn _ ->
          :ok = S3Vault.stage_drop_document(ctx.scope, "document_1")
          send(me, :committing)
          receive(do: (:go -> :ok))
          S3Vault.shred(ctx.scope, ref)
        end)
      end)

    assert_receive :committing, 5_000
    purge = Task.async(fn -> EctoNetworkData.purge(ctx.scope) end)

    assert Enum.any?(1..500, fn _ ->
             Process.sleep(10)
             waiting_for_a_lock?()
           end)

    send(retirement.pid, :go)

    assert Task.await(retirement, 15_000) == :ok
    assert Task.await(purge, 15_000) == :ok
    nothing_left(ctx)
  end

  test "AD9 a file recorded while its network is deleted leaves no object", ctx do
    key = sent(ctx, ctx.scope).object_key
    me = self()
    file = %{object_key: key, format: nil, wrapped_key: <<1>>, size: 6}
    ref = "vault_" <> String.duplicate("a", 64)

    recording =
      Task.async(fn ->
        Repo.transaction(fn ->
          :ok = Records.commit(ctx.scope, ref, file, VaultSuite.meta(%{}))
          send(me, :committing)
          receive(do: (:go -> :ok))
        end)
      end)

    assert_receive :committing, 5_000
    :ok = against(recording, fn -> EctoNetworkData.purge(ctx.scope) end)
    assert count("vault_files") == 0
    nothing_left(ctx)
  end

  test "AD9 the object of a part is announced before the part arrives", ctx do
    {:ok, handle} = S3Vault.stage_open(ctx.scope, ctx.upload, 1)
    assert count("vault_deletions") == 1
    :ok = S3Vault.stage_abort(handle)
    :ok = remove_all()
    assert count("vault_deletions") == 0
  end

  test "AD9 a network deleted while a part arrives gets neither its rows nor its object back",
       ctx do
    {:ok, handle} = S3Vault.stage_open(ctx.scope, ctx.upload, 1)
    {:ok, handle} = S3Vault.stage_write(handle, "secret bytes")
    :ok = EctoNetworkData.purge(ctx.scope)

    # what says that the upload is being written does not bring its row back
    {:ok, handle} = S3Vault.stage_write(%{handle | touched: handle.touched - 60_000}, "more")
    assert count("vault_uploads") == 0

    assert S3Vault.stage_close(handle) == {:error, :upload_expired}
    assert count("vault_parts") == 0
    assert count("vault_uploads") == 0
    nothing_left(ctx)
  end

  test "AD9 a part that arrives slowly keeps its announcement", ctx do
    {:ok, handle} = S3Vault.stage_open(ctx.scope, ctx.upload, 1)
    Repo.query!("UPDATE knowledge.vault_deletions SET not_before = now() - interval '1 second'")
    {:ok, handle} = S3Vault.stage_write(%{handle | touched: handle.touched - 60_000}, "y")
    :ok = S3Vault.remove_pending()
    assert {:ok, _} = S3Vault.stage_close(handle)
    assert S3Vault.stage_parts(ctx.scope, ctx.upload) == %{1 => 1}
  end

  test "AD9 the cleaner queues the objects of parts that have no upload", ctx do
    :ok = stage(ctx.scope, ctx.upload, 1, "kept")
    orphan = VaultSuite.upload()
    :ok = stage(ctx.scope, orphan, 1, "orphan")
    Repo.query!("DELETE FROM knowledge.vault_uploads WHERE upload = $1", [orphan])

    :ok = remove_all()
    assert count("vault_parts") == 1
    assert count("vault_deletions") == 0
    assert [_] = S3Stub.objects(ctx.stub)
    assert read(ctx.scope, ctx.upload, 1) == "kept"
  end

  # -- the temporary files ------------------------------------------------------------

  test "AD9 a file that cannot be read is an error without credentials", ctx do
    assert S3.put_file(ctx.stub.config, "acme/x", Path.join(ctx.scratch, "gone")) ==
             {:error, {:transport, :enoent}}
  end

  test "AD9 a file removed while it is sent is still sent whole", ctx do
    File.mkdir_p!(ctx.scratch)
    path = Path.join(ctx.scratch, "going")
    content = :binary.copy("x", 1_000_000)
    File.write!(path, content)

    config = %{
      ctx.stub.config
      | request: fn method, request, options, extra ->
          File.rm(path)
          :httpc.request(method, request, options, extra)
        end
    }

    assert S3.put_file(config, "acme/x", path) == :ok
    assert raw(ctx.stub, "acme/x") == content
  end

  defp aged(path) do
    File.write!(path, "x")
    File.touch!(path, System.os_time(:second) - 2 * 86_400)
    path
  end

  test "AD9 old temporary files are removed while the server runs, never one in use", ctx do
    path = Scratch.reserve(ctx.scratch)
    aged(path)
    left = aged(Path.join(ctx.scratch, "left.part"))

    send(Process.whereis(Scratch), {:sweep, ctx.scratch})
    _ = :sys.get_state(Scratch)

    assert File.exists?(path)
    refute File.exists?(left)
    :ok = Scratch.release(path)
  end

  test "AD9 the folder of the temporary files is of this user, and nobody else reads it", ctx do
    dir = Scratch.default_dir()
    probe = Path.join(System.tmp_dir!(), "uid-#{System.unique_integer([:positive])}")
    File.write!(probe, "")
    uid = File.stat!(probe).uid
    File.rm!(probe)

    assert Path.basename(dir) == "tejente-parts-#{uid}"

    # a link where the folder should be is refused
    File.mkdir_p!(ctx.scratch)
    linked = Path.join(ctx.scratch, "linked")
    File.ln_s!(System.tmp_dir!(), linked)
    assert_raise RuntimeError, ~r/temporary folder/, fn -> Scratch.reserve(linked) end
  end
end
