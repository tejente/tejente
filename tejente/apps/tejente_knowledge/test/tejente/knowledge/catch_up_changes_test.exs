defmodule Tejente.Knowledge.CatchUpChangesTest do
  @moduledoc "CH1-CH4 (SPRINT-146): how two states of a claim compare, and in which order changes are told."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.History.Domain.Changes

  defp at(state, extra \\ []),
    do: Map.merge(%{state: state, area: "a", same_text?: true}, Map.new(extra))

  test "CH1 a claim that was not there is new, and says what is wrong with it" do
    assert Changes.kinds(nil, at(:active)) == [:new]
    assert Changes.kinds(nil, at(:historical)) == [:new]
    assert Changes.kinds(nil, at(:disputed)) == [:disputed, :new]
    assert Changes.kinds(nil, at(:suspect)) == [:in_doubt, :new]
    assert Changes.kinds(at(:proposed), at(:active)) == [:new]
    # a proposal that waits or was rejected is not a change, nor what was created and archived
    for state <- [:proposed, :rejected, :archived],
        do: assert(Changes.kinds(nil, at(state)) == [])

    assert Changes.kinds(at(:proposed), at(:rejected)) == []
  end

  test "CH2 states are compared, not what happened between them" do
    for state <- [:active, :suspect, :disputed, :expired, :archived, :historical],
        do: assert(Changes.kinds(at(state), at(state)) == [], inspect(state))
  end

  test "CH3 each kind of change, the most important first" do
    changed = at(:active, same_text?: false)

    assert Changes.kinds(at(:active), at(:active, area: "b")) == [:moved]
    assert Changes.kinds(changed, at(:active)) == [:changed]
    assert Changes.kinds(changed, at(:suspect, area: "b")) == [:in_doubt, :changed, :moved]
    assert Changes.kinds(at(:active), at(:archived)) == [:archived]
    assert Changes.kinds(changed, at(:archived)) == [:archived, :changed]
    assert Changes.kinds(at(:active), at(:disputed)) == [:disputed]
    assert Changes.kinds(at(:active), at(:expired)) == [:expired]
    assert Changes.kinds(at(:disputed), at(:suspect)) == [:in_doubt]

    for state <- [:archived, :disputed, :suspect, :expired],
        do: assert(Changes.kinds(at(state), at(:active)) == [:valid_again], inspect(state))

    assert Changes.kinds(at(:archived), at(:suspect)) == [:in_doubt]
  end

  test "CH4 what can no longer be taken as good goes first, then rules, then the latest" do
    item = fn id, kind, type, second ->
      %{id: id, kinds: [kind], type: type, at: DateTime.add(~U[2026-12-01 00:00:00Z], second)}
    end

    items = [
      item.("n", :new, :rule, 9),
      item.("v", :valid_again, :fact, 1),
      item.("m", :moved, :fact, 2),
      item.("c", :changed, :fact, 9),
      item.("e", :expired, :fact, 1),
      item.("s", :in_doubt, :fact, 1),
      item.("d", :disputed, :fact, 1),
      item.("af", :archived, :fact, 9),
      item.("ap", :archived, :procedure, 1),
      item.("ad", :archived, :decision, 2),
      item.("ar", :archived, :rule, 3)
    ]

    assert Enum.map(Enum.sort_by(items, &Changes.key/1), & &1.id) ==
             ~w(ar ad ap af d s e c m v n)
  end

  test "CH18 compared with each earlier state: every difference, each from the latest that has it" do
    at = fn state, area, same? -> %{state: state, area: area, same_text?: same?} end
    now = %{state: :active, area: "a"}
    same = at.(:active, "a", true)
    archived = at.(:archived, "a", true)
    other = at.(:active, "a", false)

    assert Changes.against([same], now) == :same
    assert Changes.against([nil], %{state: :archived, area: "a"}) == :same

    assert Changes.against([archived, same], now) ==
             {:differs, [:valid_again], %{valid_again: archived}}

    assert Changes.against([other, archived, same], now) ==
             {:differs, [:changed, :valid_again], %{changed: other, valid_again: archived}}

    assert Changes.against([nil, same], now) == {:differs, [:new], %{new: nil}}

    # the latest state only moved: that it had expired meanwhile is told all the same
    expired = %{state: :expired, area: "a"}
    was = at.(:active, "b", true)
    meanwhile = at.(:expired, "b", true)

    assert Changes.against([was, meanwhile], expired) ==
             {:differs, [:expired, :moved], %{expired: was, moved: meanwhile}}
  end
end
