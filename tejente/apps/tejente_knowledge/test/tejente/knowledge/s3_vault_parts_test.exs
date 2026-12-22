defmodule Tejente.Knowledge.S3VaultPartsTest do
  # AD9: the parts of uploads with the vault on S3. A stub stands in for the server, so these run everywhere;
  # that a real server takes the same requests is the shared suite's (`vault_suite_test.exs`).
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope

  alias Tejente.Knowledge.Shared.Infrastructure.{
    DiskVault,
    EctoUnitOfWork,
    EctoUploadClaims,
    Repo,
    S3,
    S3Vault
  }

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

    assert_raise RuntimeError, ~r/part 1 is unavailable/, fn -> read(ctx.scope, ctx.upload, 1) end

    S3Stub.fail(ctx.stub, fn _, _ -> nil end)

    for altered <- [
          binary_part(good, 0, byte_size(good) - 100),
          good <> "more",
          binary_part(good, 0, 100) <> "?" <> binary_part(good, 101, byte_size(good) - 101)
        ] do
      :ok = S3.put(ctx.stub.config, key, altered)

      assert_raise RuntimeError, ~r/part 1 cannot be opened/, fn ->
        read(ctx.scope, ctx.upload, 1)
      end
    end

    :ok = S3.delete(ctx.stub.config, key)

    assert_raise RuntimeError, ~r/part 1 cannot be opened/, fn ->
      read(ctx.scope, ctx.upload, 1)
    end

    assert_raise RuntimeError, ~r/part 2 cannot be opened/, fn ->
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
end
