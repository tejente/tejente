defmodule Tejente.Knowledge.ReviewReadsAnswers do
  @moduledoc """
  PF27 (SPRINT-161): the full answers are those saved from the code that read item by item, in
  `test/fixtures/review_reads`. `SAVE_ANSWERS=1` writes them again: only for a change that means to change
  what is answered, and after reading the difference.

  Not run by default (`test_helper.exs`): `mix test --only saved_answers`.
  """
  import ExUnit.Assertions

  alias Tejente.Knowledge.Test.ReviewReadsWorld, as: World

  def check(w, adapters) do
    answers = w |> World.build() |> World.answers()
    path = Path.expand("../../fixtures/review_reads/#{adapters}.txt", __DIR__)

    if System.get_env("SAVE_ANSWERS"), do: File.write!(path, answers)

    saved = File.read!(path)
    assert answers == saved
    covered(saved)
  end

  # what is compared has to be there: with no search in the window of `explore` these lists are empty, and
  # nothing of how they are read would be checked
  defp covered(saved) do
    sections =
      for section <- String.split(saved, ~r/^## /m, trim: true), into: %{} do
        [name, answer] = String.split(section, "\n", parts: 2)
        {name, answer}
      end

    for actor <- ~w(marta pedro ana luis),
        {name, shown} <- [
          {"explore weak", "weak: true"},
          {"explore likely_gaps", "without an active answer"},
          {"explore likely_gaps", "weak_questions: [\n"},
          {"explore popular", ~r/asked \d+ time\(s\)/},
          {"explore for_me", "question: "},
          {"explore answerable", "question: "}
        ] do
      assert sections["#{actor} #{name}"] =~ shown, "#{actor} #{name} has no #{inspect(shown)}"
    end
  end
end

defmodule Tejente.Knowledge.ReviewReadsAnswersMemoryTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.TrayStore
  alias Tejente.Knowledge.Test.ReviewReadsWorld, as: World

  @tag :saved_answers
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

  @tag :saved_answers
  @tag timeout: 300_000
  test "PF27 the review, the skills, explore and pending answer the same as before, in Postgres" do
    w = Postgres.world(areas: World.areas(), actors: World.actors())
    Tejente.Knowledge.ReviewReadsAnswers.check(w, "postgres")
  end
end
