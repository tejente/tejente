defmodule Tejente.Knowledge.Shared.Domain.IsoDurationLongestTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.IsoDuration

  test "PF24 no date is moved by more days than the longest of a duration" do
    dates = Date.range(~D[2024-01-01], ~D[2029-01-01])

    for iso <- ~w(P14D P2W P1M P2M P12M P1Y P1Y1M1D) do
      duration = IsoDuration.new!(iso)
      longest = IsoDuration.longest_days(duration)

      spans =
        for date <- dates do
          from = DateTime.new!(date, ~T[10:00:00], "Etc/UTC")
          DateTime.diff(IsoDuration.add(from, duration), from, :day)
        end

      assert Enum.max(spans) <= longest, iso
    end
  end
end
