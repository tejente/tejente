defmodule Tejente.Knowledge.Postgres.CodecTest do
  @moduledoc "B2: Elixir terms survive a round trip through `jsonb` (ADR-030)."
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Tejente.Knowledge.Shared.Infrastructure.Codec

  defmodule Sample do
    @moduledoc false
    defstruct [:id, :state, :at, tags: []]
  end

  defp round_trip(term),
    do: term |> Codec.encode() |> Jason.encode!() |> Jason.decode!() |> Codec.decode()

  test "scalars, strings and lists are stored as they are" do
    for term <- [nil, true, false, 0, -3, 2.5, "text", [], [1, "a", nil]] do
      assert round_trip(term) == term
      assert Codec.encode(term) == term
    end
  end

  test "atoms come back as atoms, not strings" do
    assert round_trip(:active) == :active
    mixed = %{"state" => "active", state: :active}
    assert round_trip(mixed) == mixed
  end

  test "maps keep atom keys, string keys and mixed keys apart" do
    for term <- [
          %{},
          %{a: 1},
          %{"a" => 1},
          %{:a => [%{b: 2}], 1 => :x},
          %{{:a, 1} => "tuple key"}
        ] do
      assert round_trip(term) == term
    end
  end

  test "dates keep their kind and their precision" do
    millis = ~U[2026-12-10 10:00:00.000Z]
    micros = ~U[2026-12-10 10:00:00.123456Z]
    whole = ~U[2026-12-10 10:00:00Z]

    for term <- [millis, micros, whole, ~D[2026-12-10], ~N[2026-12-10 10:00:00.5]] do
      assert round_trip(term) == term
    end

    assert round_trip(millis).microsecond == {0, 3}
  end

  test "structs, tuples and sets come back with their shape" do
    sample = %Sample{id: "c1", state: :active, at: ~U[2026-12-10 10:00:00.000Z], tags: [:a, "b"]}

    assert round_trip(sample) == sample
    assert round_trip({:ok, 1, "x"}) == {:ok, 1, "x"}
    assert round_trip(MapSet.new([1, 2])) == MapSet.new([1, 2])
    assert round_trip(%{claim: sample}) == %{claim: sample}
  end

  test "NUL characters, which Postgres rejects in text, are dropped" do
    assert round_trip("a\u0000b") == "ab"
    assert round_trip(%{k: ["x\u0000"]}) == %{k: ["x"]}
  end

  test "a map that looks like a tag is not mistaken for one" do
    for term <- [%{"$a" => "x"}, %{"$dt" => "nope"}, %{"$s" => "Elixir.String", "f" => %{}}] do
      assert round_trip(term) == term
    end
  end

  property "any term round-trips" do
    check all(term <- any_term()) do
      assert round_trip(term) == term
    end
  end

  defp tuple_pair(left, right), do: StreamData.tuple({left, right})

  defp any_term do
    leaf =
      StreamData.one_of([
        StreamData.constant(nil),
        StreamData.boolean(),
        StreamData.integer(),
        StreamData.float(),
        StreamData.string(:printable, max_length: 8),
        StreamData.member_of([:active, :open, :historical]),
        StreamData.map(
          StreamData.integer(0..4_000_000_000),
          &DateTime.from_unix!(&1, :millisecond)
        )
      ])

    StreamData.tree(leaf, fn inner ->
      StreamData.one_of([
        StreamData.list_of(inner, max_length: 4),
        # few keys: map_of/3 would run out of distinct ones and raise
        inner
        |> tuple_pair(StreamData.member_of([:a, :b, "c"]))
        |> StreamData.list_of(max_length: 3)
        |> StreamData.map(fn pairs -> Map.new(pairs, fn {v, k} -> {k, v} end) end),
        StreamData.tuple({inner, inner})
      ])
    end)
  end
end
