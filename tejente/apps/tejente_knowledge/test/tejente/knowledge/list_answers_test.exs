defmodule Tejente.Knowledge.ListAnswers do
  @moduledoc """
  PF33 (SPRINT-163): the pages, totals, items and cursors of the lists of documents, works, cases and
  pointers, the counter of documents waiting and the usage of an area are those saved from the code that
  loaded everything, in `test/fixtures/lists`, the same for both adapters. `SAVE_ANSWERS=1` writes them
  again: only for a change that means to change what is answered, and after reading the difference.

  Not run by default (`test_helper.exs`): `mix test --only saved_answers`.
  """
  import ExUnit.Assertions

  alias Tejente.Knowledge.Test.ListsWorld, as: World

  @dir Path.expand("../../fixtures/lists", __DIR__)

  def check(w) do
    w = World.build(w)

    for list <- [:documents, :work, :cases, :pointers, :counters, :related] do
      path = Path.join(@dir, "#{list}.txt")
      answers = World.answers(w, list)
      if System.get_env("SAVE_ANSWERS"), do: File.write!(path, answers)
      compared_something!(list, answers)
      refute answers =~ "NotLoaded"
      saved = File.read!(path)
      assert answers == saved, "#{list} differs at line #{first_difference(answers, saved)}"
    end
  end

  # a world whose lists were empty would compare nothing
  defp compared_something!(:counters, answers) do
    assert answers =~ ~r/pending: [1-9]/
    assert answers =~ ~r/claims: [1-9]/ and answers =~ ~r/disputes: [1-9]/
    assert answers =~ ~r/documents: [1-9]/ and answers =~ ~r/gaps: [1-9]/
  end

  defp compared_something!(:related, answers) do
    assert length(Regex.scan(~r/id: "work_/, answers)) > 40
    # also to the question with no word to compare: the works linked to the claims found, by name
    assert answers =~ ~r/ del año .*\n.*works: \[\[area: .*title: "/
    assert answers =~ ~r/id: "doc_/
  end

  defp compared_something!(list, answers) do
    lines = String.split(answers, "\n")
    pages = Enum.filter(lines, &String.starts_with?(&1, "  ["))
    items = pages |> Enum.flat_map(&Regex.scan(~r/\b[0-9a-f]{10}\b/, &1)) |> length()
    # every filter finds something for somebody, but the areas that do not exist
    assert empty_commands(lines) == []
    further = Enum.count(lines, &(&1 =~ ~r/next_cursor: "/))
    assert items > 300 and further > 20, "#{list}: #{items} items, #{further} cursors"
  end

  defp empty_commands(lines) do
    found =
      lines
      |> Enum.take_while(&(&1 != "items"))
      |> Enum.reduce({nil, %{}}, fn
        "  " <> page, {command, found} ->
          {command, Map.update!(found, command, &(&1 or page =~ ~r/\[[0-9a-f]{10}/))}

        "", acc ->
          acc

        walk, {_command, found} ->
          [_member, command] = String.split(walk, " ", parts: 2)
          {command, Map.put_new(found, command, false)}
      end)
      |> elem(1)

    for {command, false} <- found, not (command =~ "nope"), do: command
  end

  defp first_difference(a, b) do
    [a, b]
    |> Enum.map(&String.split(&1, "\n"))
    |> Enum.zip()
    |> Enum.with_index(1)
    |> Enum.find_value("end", fn {{x, y}, n} -> x != y && "#{n}:\n#{x}\n#{y}" end)
  end
end

defmodule Tejente.Knowledge.ListAnswersMemoryTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.ListsWorld, as: World

  @tag :saved_answers
  @tag timeout: 180_000
  test "PF33 the lists answer as before, in memory" do
    w = Fixture.setup(areas: World.areas(), actors: World.actors(), now: World.now())
    Tejente.Knowledge.ListAnswers.check(w)
  end
end

defmodule Tejente.Knowledge.ListAnswersPostgresTest do
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Test.ListsWorld, as: World
  alias Tejente.Knowledge.Test.Postgres

  setup_all do: Postgres.real_connections()

  @tag :saved_answers
  @tag timeout: 300_000
  test "PF33 the lists answer as before, in Postgres" do
    w = Postgres.world(areas: World.areas(), actors: World.actors(), now: World.now())
    Tejente.Knowledge.ListAnswers.check(w)
  end
end
