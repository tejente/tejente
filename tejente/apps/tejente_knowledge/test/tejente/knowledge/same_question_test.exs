defmodule Tejente.Knowledge.SameQuestionTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.SameQuestion

  @es "Que lana de roca ponemos en el cerramiento exterior"
  @en "Which stone wool do we fit on the outer cladding"

  test "ADR-036 the same question in two languages is one question when the vectors agree" do
    assert SameQuestion.same?(@es, @en, {[1.0, 0.0], [0.995, 0.0999]}, 0.9)
    refute SameQuestion.same?(@es, @en, {[1.0, 0.0], [0.0, 1.0]}, 0.9)
  end

  test "ADR-036 different facts keep two questions apart, whatever the vectors say" do
    a = "Que lana usamos en la zona A"
    b = "Which wool do we use in zone B"

    refute SameQuestion.same?(a, b, {[1.0, 0.0], [1.0, 0.0]}, 0.9)
  end

  test "the same wording still needs the same facts" do
    assert SameQuestion.same?(@es, @es)
    refute SameQuestion.same?("Que lana usamos en la zona A", "Que lana usamos en la zona B")
  end
end
