# Partitions of the web suite that fit in the database server (ADR-075). Used by scripts/verify.sh and CI.
#
#   elixir -r apps/tejente_shared/lib/tejente/shared/pool_budget.ex scripts/test_partitions.exs [partitions]
#
# `TEJENTE_DB_MAX_CONNECTIONS` is the server's `max_connections` (100 if not said). Without an argument it takes
# all that fit; with one, it fails if that many do not. The number goes to stdout, the sum to stderr.

max =
  case String.trim(System.get_env("TEJENTE_DB_MAX_CONNECTIONS") || "") do
    "" -> 100
    value -> String.to_integer(value)
  end

pools = Tejente.Shared.PoolBudget.test_pools(max)
per_process = pools |> Keyword.values() |> Enum.sum()
fit = Tejente.Shared.PoolBudget.test_partitions(max)

partitions =
  case System.argv() do
    [] -> fit
    [asked] -> String.to_integer(asked)
  end

shares = Enum.map_join(pools, " + ", fn {app, size} -> "#{app} #{size}" end)

IO.puts(
  :stderr,
  "connection budget: pools per test process #{per_process} (#{shares}); " <>
    "#{partitions} partition(s) x #{per_process} = #{partitions * per_process} " <>
    "of max_connections=#{max} (#{fit} fit)"
)

if partitions < 1 or partitions > fit do
  IO.puts(:stderr, "connection budget: #{partitions} partitions do not fit, use 1 to #{fit}")
  System.halt(1)
end

IO.puts(partitions)
