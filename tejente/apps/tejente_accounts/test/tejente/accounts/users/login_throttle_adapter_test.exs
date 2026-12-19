defmodule Tejente.Accounts.Users.LoginThrottleAdapterTest do
  # AUTH18: the real adapter, one process per node, keeps what the policy asks of it.
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Users.Infrastructure.LoginThrottle

  defp key, do: "throttle-#{System.unique_integer([:positive])}@example.com"
  @t0 ~U[2026-12-16 10:00:00.000000Z]

  test "AUTH18 it remembers the failures since an instant, oldest first, and forgets the others" do
    key = key()
    :ok = LoginThrottle.record_failure(key, @t0)
    :ok = LoginThrottle.record_failure(key, DateTime.add(@t0, 60))
    :ok = LoginThrottle.record_failure(key, DateTime.add(@t0, 120))

    assert LoginThrottle.recent_failures(key, DateTime.add(@t0, -1)) ==
             [@t0, DateTime.add(@t0, 60), DateTime.add(@t0, 120)]

    assert LoginThrottle.recent_failures(key, DateTime.add(@t0, 30)) ==
             [DateTime.add(@t0, 60), DateTime.add(@t0, 120)]
  end

  test "AUTH18 clearing forgets one key and only that one" do
    one = key()
    two = key()
    :ok = LoginThrottle.record_failure(one, @t0)
    :ok = LoginThrottle.record_failure(two, @t0)

    :ok = LoginThrottle.clear(one)

    assert LoginThrottle.recent_failures(one, DateTime.add(@t0, -1)) == []
    assert length(LoginThrottle.recent_failures(two, DateTime.add(@t0, -1))) == 1
  end

  test "AUTH18 a key that never failed has no failures" do
    assert LoginThrottle.recent_failures(key(), @t0) == []
  end

  test "AUTH18 what is long past is dropped when new failures arrive, so the memory is bounded" do
    key = key()
    for n <- 1..50, do: LoginThrottle.record_failure(key, DateTime.add(@t0, n))
    :ok = LoginThrottle.record_failure(key, DateTime.add(@t0, 5_000))

    assert LoginThrottle.recent_failures(key, DateTime.add(@t0, -1)) |> length() <= 16
  end
end
