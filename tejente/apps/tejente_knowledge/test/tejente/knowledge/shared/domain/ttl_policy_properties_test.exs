defmodule Tejente.Knowledge.Shared.Domain.TtlPolicyPropertiesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Tejente.Knowledge.Shared.Domain.{IsoDuration, TtlPolicy}

  @now ~U[2026-01-31 10:00:00Z]
  @tags ~w(prices legal safety other)

  defp duration do
    gen all(y <- integer(0..2), m <- integer(0..14), d <- integer(0..40), y + m + d > 0) do
      "P" <>
        if(y > 0, do: "#{y}Y", else: "") <>
        if(m > 0, do: "#{m}M", else: "") <> if(d > 0, do: "#{d}D", else: "")
    end
  end

  defp ttl do
    one_of([
      constant(nil),
      duration(),
      map(list_of(tuple({member_of(["default" | @tags]), duration()}), max_length: 4), &Map.new/1)
    ])
  end

  defp after_now(iso), do: IsoDuration.add(@now, IsoDuration.new!(iso))
  defp durations(nil), do: []
  defp durations(iso) when is_binary(iso), do: [iso]
  defp durations(map), do: Map.values(map)

  property "CL6 the validity never exceeds the longest duration of the area policy" do
    check all(ttl <- ttl(), tags <- map(list_of(member_of(@tags), max_length: 4), &Enum.uniq/1)) do
      case TtlPolicy.default_valid_until(%{ttl: ttl}, @now, tags) do
        nil ->
          assert durations(ttl) == [] or (is_map(ttl) and not Map.has_key?(ttl, "default"))

        until ->
          longest = ttl |> durations() |> Enum.map(&after_now/1) |> Enum.max(DateTime)
          assert DateTime.compare(until, longest) != :gt
      end
    end
  end

  property "CL6 once a tag of the claim has a TTL, adding a tag never extends the validity" do
    check all(
            ttl <-
              map(
                list_of(tuple({member_of(@tags), duration()}), min_length: 1, max_length: 4),
                &Map.new/1
              ),
            with_ttl <- member_of(Map.keys(ttl)),
            others <- map(list_of(member_of(@tags), max_length: 3), &Enum.uniq/1),
            extra <- member_of(@tags)
          ) do
      tags = Enum.uniq([with_ttl | others])
      before = TtlPolicy.default_valid_until(%{ttl: ttl}, @now, tags)
      later = TtlPolicy.default_valid_until(%{ttl: ttl}, @now, Enum.uniq([extra | tags]))
      assert DateTime.compare(later, before) != :gt
    end
  end
end
