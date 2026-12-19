defmodule Tejente.Knowledge.EffectiveLevelTest do
  # RP15, RP16: the one calculation of what an actor may do in an area, person ∩ key.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.{Area, EffectiveLevel, NetworkConfig, WritePolicy}

  defp area(audience),
    do: %Area{id: "a", owner: "role:boss", policy: %WritePolicy{default_visibility: audience}}

  defp config(extra \\ []), do: struct!(NetworkConfig, extra)
  defp person(roles \\ []), do: %{id: "p", kind: :person, roles: roles}

  test "RP15 levels are cumulative" do
    levels = [nil, :read, :propose, :write, :decide, :owner]

    for {level, i} <- Enum.with_index(levels), {needed, j} <- Enum.with_index(levels), j > 0 do
      assert EffectiveLevel.includes?(level, needed) == j <= i
    end
  end

  test "RP15 the owner owns; the area configuration keeps letting write; a cell alone gives its level" do
    assert EffectiveLevel.level(config(), person(["role:boss"]), area("internal")) == :owner
    assert EffectiveLevel.level(config(), person(), area("internal")) == :write
    assert EffectiveLevel.level(config(), person(), area("role:x")) == nil

    for level <- [:read, :propose, :write] do
      cells = config(role_cells: %{{"role:r", "a"} => level})
      assert EffectiveLevel.level(cells, person(["role:r"]), area("role:x")) == level
      # no denial: a cell never takes away what the configuration gives
      assert EffectiveLevel.level(cells, person(["role:r"]), area("internal")) == :write
    end
  end

  test "RP16 the key only lowers: never above the person, never above what it allows" do
    limited = config(key_ceilings: %{"p" => :read})

    assert EffectiveLevel.level(limited, person(["role:boss"]), area("internal")) == :read
    assert EffectiveLevel.level(limited, person(), area("role:x")) == nil

    assert EffectiveLevel.level(
             config(key_ceilings: %{"other" => :read}),
             person(),
             area("public")
           ) == :write
  end

  test "SPRINT-031 effective/3 explains the layers: owner, door, cells and the key cap" do
    owner = EffectiveLevel.effective(config(), person(["role:boss"]), area("internal"))
    assert %{person: :owner, key: nil, level: :owner, key_limited: false} = owner
    assert [%{kind: :owner, role: "role:boss", level: :owner}] = owner.sources

    door = EffectiveLevel.effective(config(), person(), area("internal"))
    assert %{person: :write, level: :write} = door
    assert [%{kind: :door, level: :write, why: :internal}] = door.sources

    cells = config(role_cells: %{{"role:r", "a"} => :propose})
    cell = EffectiveLevel.effective(cells, person(["role:r"]), area("role:x"))
    assert %{person: :propose, key: nil, level: :propose, key_limited: false} = cell
    assert [%{kind: :cell, role: "role:r", level: :propose}] = cell.sources

    limited =
      EffectiveLevel.effective(
        config(role_cells: %{{"role:r", "a"} => :write}, key_ceilings: %{"p" => :read}),
        person(["role:r"]),
        area("role:x")
      )

    assert %{person: :write, key: :read, level: :read, key_limited: true} = limited
    assert [%{kind: :cell, role: "role:r", level: :write}] = limited.sources

    # a key never gives more than the person has
    none =
      EffectiveLevel.effective(config(key_ceilings: %{"p" => :read}), person(), area("role:x"))

    assert %{person: nil, key: :read, level: nil, key_limited: false} = none
  end
end
