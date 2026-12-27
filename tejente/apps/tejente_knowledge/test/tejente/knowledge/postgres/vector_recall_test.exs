defmodule Tejente.Knowledge.Postgres.VectorRecallTest do
  @moduledoc """
  B3, ADR-031 (TN9): one HNSW index serves every network, so the network filter
  is applied while the index is scanned. A small network next to a big one must
  still get its k nearest vectors, through the index.
  """
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  @dimensions Application.compile_env!(:tejente_knowledge, :embedding_dimensions)
  @uow Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork
  @vectors Tejente.Knowledge.Search.Infrastructure.EctoVectorIndex

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    %{big: Scope.new("big"), small: Scope.new("small")}
  end

  defp vector(i, j \\ nil), do: Enum.map(0..(@dimensions - 1), &component(&1, i, j))
  defp component(n, n, _j), do: 1.0
  defp component(n, _i, n), do: 0.01
  defp component(_n, _i, _j), do: 0.0

  defp fill(scope, entries) do
    @uow.in_area(scope, "a", fn tx ->
      for {id, vector} <- entries,
          do: @vectors.upsert(tx, id, vector, %{area: "a", kind: :claim, model: "m"})
    end)
  end

  # Sorting and sequential scans off: the planner has to walk the HNSW index.
  defp through_the_index(fun) do
    {:ok, result} =
      Repo.transaction(fn ->
        Repo.query!("SET LOCAL enable_seqscan = off")
        Repo.query!("SET LOCAL enable_sort = off")
        fun.()
      end)

    result
  end

  test "TN9 a small network gets its k nearest behind a big network's closer vectors", ctx do
    fill(ctx.big, for(n <- 0..299, do: {"big_#{n}", vector(0, 1 + rem(n, 60))}))
    fill(ctx.small, for(n <- 0..2, do: {"small_#{n}", vector(5 + n)}))

    hits = through_the_index(fn -> @vectors.nearest(ctx.small, vector(0), 3, %{}) end)

    assert hits |> Enum.map(& &1.id) |> Enum.sort() == ["small_0", "small_1", "small_2"]

    assert length(through_the_index(fn -> @vectors.nearest(ctx.big, vector(0), 10, %{}) end)) ==
             10
  end

  # Behind a pooler in transaction mode each transaction may get a connection nobody prepared (ADR-075).
  test "TN9 the search sets its own scan, whatever the connection comes with", ctx do
    fill(ctx.big, for(n <- 0..299, do: {"big_#{n}", vector(0, 1 + rem(n, 60))}))
    fill(ctx.small, for(n <- 0..2, do: {"small_#{n}", vector(5 + n)}))

    hits =
      through_the_index(fn ->
        Repo.query!("SET LOCAL hnsw.iterative_scan = off")
        @vectors.nearest(ctx.small, vector(0), 3, %{})
      end)

    assert hits |> Enum.map(& &1.id) |> Enum.sort() == ["small_0", "small_1", "small_2"]
  end

  test "TN9 the search of a network never returns another network's vectors", ctx do
    fill(ctx.big, [{"shared_id", vector(0)}, {"only_big", vector(1)}])
    fill(ctx.small, [{"shared_id", vector(2)}])

    assert [%{id: "shared_id"}] = @vectors.nearest(ctx.small, vector(0), 5, %{})

    assert ctx.big |> then(&@vectors.nearest(&1, vector(0), 5, %{})) |> Enum.map(& &1.id) == [
             "shared_id",
             "only_big"
           ]
  end

  test "TN9 the planner uses the HNSW index for a search filtered by network" do
    plan =
      through_the_index(fn ->
        Repo.query!(
          """
          EXPLAIN SELECT id FROM knowledge.vector_index WHERE network_id = $1
          ORDER BY embedding <=> $2::text::vector LIMIT 3
          """,
          ["small", Tejente.Knowledge.Shared.Infrastructure.Sql.vector(vector(0))]
        ).rows
      end)

    assert plan |> List.flatten() |> Enum.join("\n") =~ "vector_index_embedding"
  end
end
