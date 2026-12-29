defmodule Tejente.Knowledge.BatchedReadsAnswers do
  @moduledoc """
  PF18 (SPRINT-160): the full answers are those saved from the code that read one by one, in
  `test/fixtures/batched_reads`. `SAVE_ANSWERS=1` writes them again: only for a change that means to change
  what is answered, and after reading the difference.
  """
  import ExUnit.Assertions

  alias Tejente.Knowledge.Test.BatchedReadsWorld, as: World

  def check(w, adapters) do
    answers = w |> World.build() |> World.answers()
    path = Path.expand("../../fixtures/batched_reads/#{adapters}.txt", __DIR__)

    if System.get_env("SAVE_ANSWERS"), do: File.write!(path, answers)

    assert answers == File.read!(path)
  end
end

defmodule Tejente.Knowledge.BatchedReadsAnswersMemoryTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Test.BatchedReadsWorld, as: World
  alias Tejente.Knowledge.Test.Fixture

  test "PF18 a search, a claim and a card answer the same as before, in memory" do
    w = Fixture.setup(areas: World.areas(), actors: World.actors())
    Tejente.Knowledge.BatchedReadsAnswers.check(w, "memory")
  end
end

defmodule Tejente.Knowledge.BatchedReadsAnswersPostgresTest do
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Test.BatchedReadsWorld, as: World
  alias Tejente.Knowledge.Test.Postgres

  setup_all do: Postgres.real_connections()

  test "PF18 a search, a claim and a card answer the same as before, in Postgres" do
    w = Postgres.world(areas: World.areas(), actors: World.actors())
    Tejente.Knowledge.BatchedReadsAnswers.check(w, "postgres")
  end
end
