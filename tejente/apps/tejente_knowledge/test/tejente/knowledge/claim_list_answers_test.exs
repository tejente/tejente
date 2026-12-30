defmodule Tejente.Knowledge.ClaimListAnswers do
  @moduledoc """
  PF30 (SPRINT-162): the pages, totals, items and cursors of `list_claims` are those saved from the code that
  loaded every claim, in `test/fixtures/claim_list`, the same for both adapters. `SAVE_ANSWERS=1` writes
  them again: only for a change that means to change what is answered, and after reading the difference.

  Not run by default (`test_helper.exs`): `mix test --only saved_answers`.
  """
  import ExUnit.Assertions

  alias Tejente.Knowledge.Test.ClaimListWorld, as: World

  @path Path.expand("../../fixtures/claim_list/answers.txt", __DIR__)

  def check(w) do
    w = World.build(w)
    compared_something!(w)
    answers = World.answers(w)
    refute answers =~ "NotLoaded"
    if System.get_env("SAVE_ANSWERS"), do: File.write!(@path, answers)
    assert answers == File.read!(@path)

    # LC2: the cursors the previous release gave go on from the same place
    assert {asked, []} = World.resume(w, File.read!(@path))
    assert asked > 100
  end

  # a world whose lists were empty would compare nothing
  defp compared_something!(w) do
    totals =
      for member <- World.members(), into: %{} do
        [{_ids, total, _next, _claims} | _] = World.walk(w, member, %{})
        {member, total}
      end

    assert totals["marta"] > totals["pedro"] and totals["pedro"] > totals["agent:prices"]
    assert totals["agent:prices"] > 0

    empty =
      for cmd <- World.commands(),
          # these find nothing on purpose: no such area, author or tag, and the source not searched
          cmd[:area] != "nope" and cmd[:author] != "nobody" and cmd[:tag] != "peticion" and
            cmd != %{keywords: ["acta-obra"]},
          Enum.all?(World.members(), &match?([{[], _, _, _} | _], World.walk(w, &1, cmd))),
          do: cmd

    assert empty == []
  end
end

defmodule Tejente.Knowledge.ClaimListAnswersMemoryTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Test.ClaimListWorld, as: World
  alias Tejente.Knowledge.Test.Fixture

  @tag :saved_answers
  test "PF30 list_claims answers and follows old cursors as before, in memory" do
    w = Fixture.setup(areas: World.areas(), actors: World.actors(), now: World.now())
    Tejente.Knowledge.ClaimListAnswers.check(w)
  end
end

defmodule Tejente.Knowledge.ClaimListAnswersPostgresTest do
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Test.ClaimListWorld, as: World
  alias Tejente.Knowledge.Test.Postgres

  setup_all do: Postgres.real_connections()

  @tag :saved_answers
  @tag timeout: 180_000
  test "PF30 list_claims answers and follows old cursors as before, in Postgres" do
    w = Postgres.world(areas: World.areas(), actors: World.actors(), now: World.now())
    Tejente.Knowledge.ClaimListAnswers.check(w)
  end
end
