defmodule Tejente.Knowledge.Postgres.UploadClaimsTest do
  # CU31: the claim of a completion, one row in Postgres taken by one statement, its time kept by the database.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, EctoUploadClaims, Repo}
  alias Tejente.Knowledge.Test.Postgres

  @upload "upload-0123456789abcdef"

  setup do
    :ok = Postgres.real_connections_for_a_test()
    Postgres.empty!()
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual) end)
    %{scope: Scope.new("acme")}
  end

  defp expire,
    do: Repo.query!("UPDATE knowledge.upload_claims SET expires_at = clock_timestamp()", [])

  test "CU31 one holds the claim of an upload, and of each network apart", %{scope: scope} do
    assert EctoUploadClaims.acquire(scope, @upload, "a", 60)
    refute EctoUploadClaims.acquire(scope, @upload, "b", 60)
    refute EctoUploadClaims.acquire(scope, @upload, "a", 60)
    assert EctoUploadClaims.acquire(Scope.new("globex"), @upload, "b", 60)
  end

  test "CU31 many at once, one takes it", %{scope: scope} do
    got =
      1..20
      |> Task.async_stream(&EctoUploadClaims.acquire(scope, @upload, "h#{&1}", 60),
        max_concurrency: 10
      )
      |> Enum.map(fn {:ok, got} -> got end)

    assert Enum.count(got, & &1) == 1
  end

  test "CU31 an expired claim is taken over, and who lost it cannot renew nor release it", %{
    scope: scope
  } do
    assert EctoUploadClaims.acquire(scope, @upload, "a", 60)
    expire()
    assert EctoUploadClaims.acquire(scope, @upload, "b", 60)

    refute EctoUploadClaims.renew(scope, @upload, "a", 60)
    :ok = EctoUploadClaims.release(scope, @upload, "a")
    refute EctoUploadClaims.acquire(scope, @upload, "c", 60)
    assert EctoUploadClaims.renew(scope, @upload, "b", 60)
    :ok = EctoUploadClaims.release(scope, @upload, "b")
    assert EctoUploadClaims.acquire(scope, @upload, "c", 60)
  end

  test "CU31 a claim renewed lives longer", %{scope: scope} do
    assert EctoUploadClaims.acquire(scope, @upload, "a", 1)
    assert EctoUploadClaims.renew(scope, @upload, "a", 60)
    Process.sleep(1_100)
    refute EctoUploadClaims.acquire(scope, @upload, "b", 60)
  end

  test "CU31 a claim renewed inside a transaction cannot be taken until it ends", %{scope: scope} do
    assert EctoUploadClaims.acquire(scope, @upload, "a", 60)
    expire()
    parent = self()

    task =
      EctoUnitOfWork.in_areas(scope, [], fn tx ->
        assert EctoUploadClaims.renew(tx, @upload, "a", 60)

        task =
          Task.async(fn ->
            send(parent, :trying)
            EctoUploadClaims.acquire(scope, @upload, "b", 60)
          end)

        assert_receive :trying
        assert Task.yield(task, 200) == nil
        task
      end)

    refute Task.await(task)
  end
end
