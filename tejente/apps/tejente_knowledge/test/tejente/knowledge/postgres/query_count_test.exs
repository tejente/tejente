defmodule Tejente.Knowledge.Postgres.QueryCountTest do
  @moduledoc "PF6 (SPRINT-155): the helper that counts the queries, with a made-up operation."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.{Postgres, QueryCount}

  @moduletag :postgres

  @listing "SELECT id FROM knowledge.claims WHERE network_id = $1"
  @per_item "SELECT data FROM knowledge.claims WHERE network_id = $1 AND id = $2"

  setup_all do: Postgres.real_connections()

  # one listing and, for `per_item` of each item, a read of its own: what a new N+1 looks like
  defp operation(items, per_item) do
    Repo.query!(@listing, ["made-up"])

    for i <- 1..items, _ <- 1..per_item//1 do
      Repo.query!(@per_item, ["made-up", "claim-#{i}"])
    end
  end

  defp run(items, per_item \\ 1),
    do: elem(QueryCount.count(fn -> operation(items, per_item) end), 1)

  test "PF6 reads and statements are counted apart, with the parameters of each" do
    {_, statements} =
      QueryCount.count(fn ->
        Repo.transaction(fn -> Repo.query!(@per_item, ["made-up", "claim-1"]) end)
      end)

    assert QueryCount.numbers(statements) == {1, 3}
    assert [%{repo: :knowledge, params: ["made-up", "claim-1"]}] = QueryCount.reads(statements)
  end

  test "PF6 only the queries of the test and of its tasks are counted" do
    other =
      spawn_link(fn ->
        receive do
          {:go, from} ->
            Repo.query!(@listing, ["other"])
            send(from, :done)
        end
      end)

    {_, statements} =
      QueryCount.count(fn ->
        send(other, {:go, self()})
        assert_receive :done
        Task.await(Task.async(fn -> Repo.query!(@listing, ["task"]) end))
      end)

    assert [%{params: ["task"]}] = statements
  end

  test "PF6 one more read per item fails and names the repeated query" do
    written = %{reads: {1, 1}, statements: {1, 1}, grows: nil}
    listing = fn -> elem(QueryCount.count(fn -> Repo.query!(@listing, ["made-up"]) end), 1) end

    assert QueryCount.check("made-up", listing.(), listing.(), written) == :ok
    assert {:error, message} = QueryCount.check("made-up", run(2), run(12), written)
    assert message =~ "made-up grows with the data"
    assert message =~ "repeated 2x -> 12x: #{@per_item}"
  end

  test "PF6 a marked operation fails when it grows more and when it no longer grows" do
    written = %{reads: {3, 13}, statements: {3, 13}, grows: "SPRINT-000"}
    assert QueryCount.check("made-up", run(2), run(12), written) == :ok

    assert {:error, more} = QueryCount.check("made-up", run(2, 2), run(12, 2), written)
    assert more =~ "made-up changed its numbers"
    assert more =~ "repeated 4x -> 24x: #{@per_item}"

    assert {:error, fixed} = QueryCount.check("made-up", run(2, 0), run(12, 0), written)
    assert fixed =~ "no longer grows: take off the mark SPRINT-000"
  end

  test "PF6 the mark and the written numbers have to agree" do
    assert {:error, unmarked} =
             QueryCount.check("made-up", run(2), run(12), %{
               reads: {3, 13},
               statements: {3, 13},
               grows: nil
             })

    assert unmarked =~ "needs the mark"

    assert {:error, stale} =
             QueryCount.check("made-up", run(2), run(2), %{
               reads: {3, 3},
               statements: {3, 3},
               grows: "SPRINT-000"
             })

    assert stale =~ "the mark SPRINT-000 has to go"
  end
end
