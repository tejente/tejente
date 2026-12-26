defmodule Tejente.Knowledge.Postgres.VectorIndexTest do
  # PostgreSQL only: filters must not starve a search that goes through the HNSW index.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  @dimensions Application.compile_env!(:tejente_knowledge, :embedding_dimensions)

  defp vector(i, j \\ nil), do: Enum.map(0..(@dimensions - 1), &component(&1, i, j))

  defp component(n, n, _j), do: 1.0
  defp component(n, _i, n), do: 0.01
  defp component(_n, _i, _j), do: 0.0

  test "ST3 returns k hits of a rare area behind hundreds of closer vectors" do
    d = Postgres.world(areas: [], actors: []).d

    d.uow.in_area(d.scope, "a", fn tx ->
      for n <- 0..299,
          do: d.vectors.upsert(tx, "common_#{n}", vector(0, 1 + rem(n, 60)), meta("a"))

      for n <- 0..2, do: d.vectors.upsert(tx, "rare_#{n}", vector(5 + n), meta("b"))
    end)

    # Sorting and sequential scans off, so the planner has to walk the HNSW index.
    {:ok, hits} =
      Repo.transaction(fn ->
        Repo.query!("SET LOCAL enable_seqscan = off")
        Repo.query!("SET LOCAL enable_sort = off")
        d.vectors.nearest(d.scope, vector(0), 3, %{areas: ["b"]})
      end)

    assert hits |> Enum.map(& &1.id) |> Enum.sort() == ["rare_0", "rare_1", "rare_2"]
  end

  test "EM3 says the size of its vectors, also with no rows" do
    d = Postgres.world(areas: [], actors: []).d
    assert d.vectors.dimensions(d.scope) == @dimensions
  end

  defp meta(area), do: %{area: area, kind: :claim, model: "m"}
end
