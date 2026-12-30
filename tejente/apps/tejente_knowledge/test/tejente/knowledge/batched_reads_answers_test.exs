defmodule Tejente.Knowledge.BatchedReadsAnswers do
  @moduledoc """
  PF18 (SPRINT-160): the full answers are those saved from the code that read one by one, in
  `test/fixtures/batched_reads`. `SAVE_ANSWERS=1` writes them again: only for a change that means to change
  what is answered, and after reading the difference.

  Not run by default (`test_helper.exs`): `mix test --only saved_answers`.
  """
  import ExUnit.Assertions

  alias Tejente.Knowledge.Test.BatchedReadsWorld, as: World

  def check(w, adapters) do
    answers = w |> World.build() |> World.answers()
    path = Path.expand("../../fixtures/batched_reads/#{adapters}.txt", __DIR__)

    if System.get_env("SAVE_ANSWERS"), do: File.write!(path, answers)

    assert answers == File.read!(path)
    refute answers =~ "NotLoaded"
  end
end

defmodule Tejente.Knowledge.BatchedReadsAnswersMemoryTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Test.BatchedReadsWorld, as: World
  alias Tejente.Knowledge.Test.Fixture

  @tag :saved_answers
  test "PF18 a search, a claim and a card answer the same as before, in memory" do
    w = Fixture.setup(areas: World.areas(), actors: World.actors())
    Tejente.Knowledge.BatchedReadsAnswers.check(w, "memory")
  end
end

defmodule Tejente.Knowledge.BatchedReadsAnswersPostgresTest do
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Entities.Application.Get, as: EntityGet
  alias Tejente.Knowledge.Test.BatchedReadsWorld, as: World
  alias Tejente.Knowledge.Test.{Postgres, QueryCount}

  setup_all do: Postgres.real_connections()

  @tag :saved_answers
  test "PF18 a search, a claim and a card answer the same as before, in Postgres" do
    w = Postgres.world(areas: World.areas(), actors: World.actors())
    Tejente.Knowledge.BatchedReadsAnswers.check(w, "postgres")
  end

  test "PF16 PF17 the card of an entity reads its pointers and what hangs on it at once" do
    w = [areas: World.areas(), actors: World.actors()] |> Postgres.world() |> World.build()

    {{:ok, card}, statements} =
      QueryCount.count(fn -> EntityGet.run(w.d, "marta", %{id: w.e.erp}) end)

    assert length(card.pointers) > 5
    sent = statements |> QueryCount.reads() |> Enum.map(& &1.sql)
    reads = fn table -> Enum.filter(sent, &(&1 =~ ~r/FROM knowledge\.#{table}\b/)) end

    # asked by destination; what is linked to ERP also points at it, so no pointer is read twice
    assert [by_destination] = reads.("pointers")
    assert by_destination =~ "destination = ANY($4)"
    assert [_] = reads.("pointer_revisions")
    assert [_] = reads.("entity_links")
  end
end
