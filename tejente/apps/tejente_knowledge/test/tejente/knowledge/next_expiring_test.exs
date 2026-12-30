defmodule Tejente.Knowledge.NextExpiringTest do
  # PF24, PF25 (SPRINT-159): the next claim to warn against reading them all, over many sets of claims.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [claim: 2]

  alias Tejente.Knowledge.Shared.Application.ReviewQueue
  alias Tejente.Knowledge.Shared.Domain.IsoDuration
  alias Tejente.Knowledge.Test.Contracts.ClaimExpiryContract.HidesSecret
  alias Tejente.Knowledge.Test.Fixture

  @now ~U[2026-12-10 10:00:00Z]
  # around the ends of month and the leap day of 2028, where a later end may warn first
  @days [~D[2028-02-27], ~D[2028-02-28], ~D[2028-02-29], ~D[2028-03-01], ~D[2028-03-02]] ++
          [~D[2028-03-28], ~D[2028-03-31], ~D[2028-04-01], ~D[2028-04-30], ~D[2028-05-01]] ++
          [~D[2029-02-28], ~D[2029-03-01]]

  defp until do
    time = Enum.random([~T[00:00:00.000000], ~T[09:00:00.000000], ~T[10:00:00.000001]])
    DateTime.new!(Enum.random(@days), time, "Etc/UTC")
  end

  defp every_claim(d, duration) do
    for c <- d.claims.list(d.scope, %{area: "regulations", states: [:active]}),
        d.access.can_see?(d.scope, nil, c) do
      ends = IsoDuration.add(c.valid_until, duration)
      DateTime.add(c.valid_until, -DateTime.diff(ends, c.valid_until, :microsecond), :microsecond)
    end
    |> Enum.min(DateTime, fn -> nil end)
  end

  test "PF24 answers as reading them all, whatever the ends, the warning and what is seen" do
    :rand.seed(:exsss, {1, 2, 3})

    for round <- 1..150, warning <- ~w(P14D P1M P2M P1M1D P1Y) do
      w = Fixture.setup([])
      d = %{w.d | access: HidesSecret, config: %{w.d.config | expiry_warning: warning}}
      hidden = Enum.random([0.0, 0.5, 0.95])

      for n <- 1..Enum.random(1..40) do
        visibility = if :rand.uniform() < hidden, do: "secret", else: "company"
        fields = [state: :active, valid_until: until(), visibility: visibility]
        :ok = d.uow.in_area(d.scope, "regulations", &d.claims.save(&1, claim("c-#{n}", fields)))
      end

      found = ReviewQueue.next_expiring(d, nil, ["regulations"], @now)
      expected = every_claim(d, IsoDuration.new!(warning))

      assert {round, warning, found && DateTime.to_unix(found, :microsecond)} ==
               {round, warning, expected && DateTime.to_unix(expected, :microsecond)}
    end
  end
end
