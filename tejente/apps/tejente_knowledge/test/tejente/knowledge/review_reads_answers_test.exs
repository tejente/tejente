defmodule Tejente.Knowledge.ReviewReadsAnswers do
  @moduledoc """
  PF27 (SPRINT-161): the full answers are those saved from the code that read item by item, in
  `test/fixtures/review_reads`. `SAVE_ANSWERS=1` writes them again: only for a change that means to change
  what is answered, and after reading the difference.
  """
  import ExUnit.Assertions

  alias Tejente.Knowledge.Test.ReviewReadsWorld, as: World

  def check(w, adapters) do
    answers = w |> World.build() |> World.answers()
    path = Path.expand("../../fixtures/review_reads/#{adapters}.txt", __DIR__)

    if System.get_env("SAVE_ANSWERS"), do: File.write!(path, answers)

    assert answers == File.read!(path)
  end
end

defmodule Tejente.Knowledge.ReviewReadsAnswersMemoryTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.TrayStore
  alias Tejente.Knowledge.Test.ReviewReadsWorld, as: World

  test "PF27 the review, the skills, explore and pending answer the same as before, in memory" do
    w = Fixture.setup(areas: World.areas(), actors: World.actors())
    Tejente.Knowledge.ReviewReadsAnswers.check(%{w | d: %{w.d | trays: TrayStore}}, "memory")
  end
end

defmodule Tejente.Knowledge.ReviewReadsAnswersPostgresTest do
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Test.ReviewReadsWorld, as: World

  setup_all do: Postgres.real_connections()

  @tag timeout: 300_000
  test "PF27 the review, the skills, explore and pending answer the same as before, in Postgres" do
    w = Postgres.world(areas: World.areas(), actors: World.actors())
    Tejente.Knowledge.ReviewReadsAnswers.check(w, "postgres")
  end
end
