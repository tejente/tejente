defmodule Tejente.Knowledge.WorkDependsDomainTest do
  @moduledoc "WK30, WK31 (SPRINT-144): when a work waits, when it is stuck and which circle a new dependency closes."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Work.Domain.{Dependencies, Dependency, Work}

  @at ~U[2026-12-10 10:00:00.000Z]

  defp work(id, state \\ :open),
    do: %Work{id: id, area: "a", title: id, author: "ana", created_at: @at, state: state}

  defp dep(on, fields \\ []),
    do:
      struct!(
        %Dependency{
          id: "dep_#{on}",
          work_id: "w",
          depends_on: on,
          added_by: "ana",
          added_at: @at
        },
        fields
      )

  defp targets(states), do: Map.new(states, fn {id, state} -> {id, work(id, state)} end)

  test "WK30 an open work waits while some dependency is not done, and only an open one" do
    rows = [dep("x"), dep("y")]

    assert Dependencies.waiting?(work("w"), rows, targets(%{"x" => :done, "y" => :open}))
    refute Dependencies.waiting?(work("w"), rows, targets(%{"x" => :done, "y" => :done}))

    for state <- [:in_progress, :blocked, :done, :rejected, :obsolete],
        do:
          refute(
            Dependencies.waiting?(work("w", state), rows, targets(%{"x" => :open, "y" => :open}))
          )

    # one taken off, or whose work is no longer there, holds nothing back
    refute Dependencies.waiting?(work("w"), [dep("x", removed_at: @at)], targets(%{"x" => :open}))
    refute Dependencies.waiting?(work("w"), [dep("gone")], %{})
  end

  test "WK35 a dependency ended rejected or obsolete frees nothing and is stuck" do
    rows = [dep("x"), dep("y"), dep("z")]
    found = targets(%{"x" => :rejected, "y" => :obsolete, "z" => :done})

    assert rows |> Dependencies.stuck(found) |> Enum.map(& &1.depends_on) == ["x", "y"]
    assert Dependencies.waiting?(work("w"), rows, found)
  end

  test "WK31 a new dependency that would close a circle shows its path" do
    edges = [{"b", "c"}, {"c", "a"}]
    assert Dependencies.circle("a", ["b"], edges, fn _ -> true end) == ["a", "b", "c", "a"]
    assert Dependencies.circle("a", ["d"], edges, fn _ -> true end) == nil
    assert Dependencies.circle("a", ["a"], [], fn _ -> true end) == ["a", "a"]
  end

  test "WK31 the circle goes through what the caller sees when it can" do
    # a -> h -> a is shorter, a -> b -> c -> a is all seen
    edges = [{"h", "a"}, {"b", "c"}, {"c", "a"}]
    seen? = &(&1 != "h")

    assert Dependencies.circle("a", ["h", "b"], edges, seen?) == ["a", "b", "c", "a"]
    assert Dependencies.circle("a", ["h"], edges, seen?) == ["a", "h", "a"]
  end

  test "WK31 a hidden stretch of a circle is said once, without a number" do
    label = fn
      "h" <> _ -> nil
      id -> id
    end

    assert Dependencies.path_text(["a", "h1", "h2", "b", "a"], label) ==
             "a -> a work you cannot see -> b -> a"

    assert Dependencies.path_text(["a", "h1", "a"], label) == "a -> a work you cannot see -> a"
  end
end
