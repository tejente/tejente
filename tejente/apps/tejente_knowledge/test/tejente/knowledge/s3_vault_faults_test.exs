defmodule Tejente.Knowledge.S3VaultFaultsTest do
  # AD8: what the vault does when S3 fails. A stub stands in for the server, since no real one fails on
  # demand; compatibility with a real one is the shared suite's (`vault_suite_test.exs`).
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope

  alias Tejente.Knowledge.Shared.Infrastructure.{
    EctoUnitOfWork,
    Repo,
    S3,
    S3Vault,
    S3Vault.Cleaner
  }

  alias Tejente.Knowledge.Test.{S3Server, S3Stub, VaultSuite}

  import ExUnit.CaptureLog

  setup do
    {:ok, _} = Application.ensure_all_started(:inets)
    stub = S3Stub.start()
    S3Server.configure!(stub.config)
    %{stub: stub, scope: Scope.new("acme")}
  end

  defp meta, do: VaultSuite.meta(%{})

  defp count(table) do
    %{rows: [[count]]} = Repo.query!("SELECT count(*) FROM knowledge.#{table}", [])
    count
  end

  defp big, do: :binary.copy(<<2>>, 12 * 1_048_576)

  test "AD8 a part that fails aborts the upload and leaves no record", %{stub: stub, scope: scope} do
    S3Stub.fail(stub, fn method, query ->
      if method == "PUT" and query["partNumber"] == "2", do: 500
    end)

    assert {:error, {:s3, 500, "InternalError"}} =
             S3Vault.put_stream(scope, [big()], meta(), VaultSuite.sha(big()))

    assert S3Stub.uploads(stub) == []
    assert S3Stub.objects(stub) == []
    assert count("vault_files") == 0
    # tried three times before giving up
    assert Enum.count(S3Stub.log(stub), &match?({"PUT", %{"partNumber" => "2"}}, &1)) == 3
  end

  test "AD8 a source that raises after parts were sent aborts the upload at once", %{
    stub: stub,
    scope: scope
  } do
    failing = Stream.concat([big()], Stream.map([1], fn _ -> raise "part 2 cannot be opened" end))

    assert_raise RuntimeError, "part 2 cannot be opened", fn ->
      S3Vault.put_stream(scope, failing, meta(), VaultSuite.sha("x"))
    end

    assert Enum.any?(S3Stub.log(stub), &match?({"PUT", %{"partNumber" => "1"}}, &1))
    assert S3Stub.uploads(stub) == []
    assert S3Stub.objects(stub) == []
  end

  # one byte changed, always: writing a fixed one over it leaves it as it was one time in 256
  defp flip(raw, at) do
    <<head::binary-size(^at), byte, rest::binary>> = raw
    head <> <<Bitwise.bxor(byte, 1)>> <> rest
  end

  test "AD7 an altered object raises, whole or as a stream", %{stub: stub, scope: scope} do
    {:ok, %{ref: ref}} = S3Vault.put_stream(scope, [big()], meta(), VaultSuite.sha(big()))
    [key] = S3Stub.objects(stub)
    {:ok, _, _, raw} = S3.get(stub.config, key)

    for altered <- [
          binary_part(raw, 0, byte_size(raw) - 100),
          raw <> "more",
          "XXXX" <> binary_part(raw, 4, byte_size(raw) - 4),
          flip(raw, 100)
        ] do
      :ok = S3.put(stub.config, key, altered)

      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
        S3Vault.get(scope, ref)
      end

      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
        Enum.join(S3Vault.open(scope, ref).stream)
      end
    end
  end

  test "AD8 an S3 that has no room is said so", %{stub: stub, scope: scope} do
    S3Stub.fail(stub, fn method, _ -> if method == "PUT", do: 507 end)

    assert S3Vault.put(scope, "x", meta()) == {:error, :no_space}

    assert S3Vault.put_stream(scope, [big()], meta(), VaultSuite.sha(big())) ==
             {:error, :no_space}
  end

  test "AD7 an S3 that does not answer is an error that names no credential", %{scope: scope} do
    stub = S3Stub.start(endpoint: "http://127.0.0.1:1")
    Application.put_env(:tejente_knowledge, S3Vault, s3: stub.config)

    assert {:error, reason} = S3Vault.put(scope, "x", meta())
    refute inspect(reason) =~ "stub-secret"
    refute inspect(reason) =~ "stub-access"
    assert count("vault_files") == 0
  end

  # what `:httpc` exits with when its manager is down or slow: the call it was making, with the request
  defp exiting(method, request, _options, _extra),
    do: exit({:timeout, {GenServer, :call, [:httpc_manager, {method, request}, 5000]}})

  defp raising(_method, request, _options, _extra),
    do: raise("the client failed on #{inspect(request)}")

  defp refute_credentials(text) do
    refute text =~ "stub-access"
    refute text =~ "stub-secret"
    refute text =~ "AWS4-HMAC-SHA256"
  end

  test "AD7 an HTTP client that exits or raises is an error that names no credential", %{
    stub: stub,
    scope: scope
  } do
    for {client, name} <- [{&exiting/4, :client_exit}, {&raising/4, :client_error}] do
      Application.put_env(:tejente_knowledge, S3Vault, s3: %{stub.config | request: client})

      {result, log} =
        with_log(fn ->
          try do
            S3Vault.put(scope, "x", meta())
          catch
            kind, reason -> {kind, Exception.format(kind, reason, __STACKTRACE__)}
          end
        end)

      refute_credentials(inspect(result, limit: :infinity, printable_limit: :infinity))
      refute_credentials(log)
      assert result == {:error, {:transport, name}}
    end

    assert count("vault_files") == 0
  end

  test "AD7 the job logs what kind of failure it had, never the term" do
    secret = "AWS4-HMAC-SHA256 Credential=stub-access, stub-secret"

    for {run, named} <- [
          {fn -> exit({:noproc, {GenServer, :call, [secret]}}) end, "exit"},
          {fn -> raise ArgumentError, secret end, "ArgumentError"},
          {fn -> throw(secret) end, "throw"}
        ] do
      log =
        capture_log(fn ->
          pid = start_supervised!({Cleaner, interval: 3_600_000, run: run})
          send(pid, :run)
          # answered once the run is over
          _ = :sys.get_state(pid)
          stop_supervised!(Cleaner)
        end)

      assert log =~ "removing the objects of the vault failed"
      assert log =~ named
      refute_credentials(log)
    end
  end

  test "AD7 a file that cannot be fetched is nil whole and raises as a stream", %{
    stub: stub,
    scope: scope
  } do
    {:ok, %{ref: ref}} = S3Vault.put(scope, "x", meta())
    S3Stub.fail(stub, fn method, _ -> if method == "GET", do: 500 end)

    assert S3Vault.get(scope, ref) == nil
    %{stream: stream} = S3Vault.open(scope, ref)

    assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
      Enum.join(stream)
    end
  end

  test "AD8 an object that cannot be removed stays queued and is removed later", %{
    stub: stub,
    scope: scope
  } do
    {:ok, %{ref: ref}} = S3Vault.put(scope, "x", meta())
    :ok = S3Vault.shred(scope, ref)
    S3Stub.fail(stub, fn method, _ -> if method == "DELETE", do: 500 end)

    :ok = S3Vault.remove_pending()
    assert count("vault_deletions") == 1

    S3Stub.fail(stub, fn _, _ -> nil end)
    :ok = S3Vault.remove_pending(DateTime.add(DateTime.utc_now(), 3600))
    assert count("vault_deletions") == 0
    assert S3Stub.objects(stub) == []
  end

  test "AD8 an upload the job gave up on is not recorded, and its object goes", %{
    stub: stub,
    scope: scope
  } do
    # while the object is sent, its time runs out and the job takes it
    S3Stub.fail(stub, fn method, query ->
      if method == "PUT" and query == %{} do
        Repo.query!("UPDATE knowledge.vault_deletions SET state = 'delete'", [])
        nil
      end
    end)

    assert S3Vault.put(scope, "x", meta()) == {:error, :upload_expired}
    assert count("vault_files") == 0

    :ok = S3Vault.remove_pending()
    assert S3Stub.objects(stub) == []
    assert count("vault_deletions") == 0
  end

  test "AD8 S3 is never called inside a unit of work", %{stub: stub, scope: scope} do
    for call <- [
          fn -> S3Vault.put(scope, "x", meta()) end,
          fn -> S3Vault.put_stream(scope, ["x"], meta(), VaultSuite.sha("x")) end
        ] do
      assert_raise ArgumentError, ~r/unit of work/, fn ->
        EctoUnitOfWork.in_areas(scope, ["_vault"], fn _ -> call.() end)
      end
    end

    assert S3Stub.log(stub) == []
  end

  test "AD8 the job runs on its interval, over the networks that have something queued", %{
    stub: stub,
    scope: scope
  } do
    {:ok, %{ref: ref}} = S3Vault.put(scope, "x", meta())
    :ok = S3Vault.shred(scope, ref)

    start_supervised!({Cleaner, interval: 20})

    assert Enum.any?(1..250, fn _ ->
             Process.sleep(20)
             count("vault_deletions") == 0
           end)

    assert S3Stub.objects(stub) == []
  end
end
