defmodule TejenteWeb.Mail.TestLimitTest do
  # ML4: at most 5 tests of the mail per account and hour.
  use ExUnit.Case, async: true

  alias TejenteWeb.Mail.TestLimit

  test "ML4 five tests an hour, and the count goes down as they age" do
    key = Ecto.UUID.generate()

    for second <- 0..4, do: assert(TestLimit.take(key, 1000 + second) == :ok)
    assert TestLimit.take(key, 1005) == {:error, 3595}
    assert TestLimit.take(key, 4599) == {:error, 1}
    # the first one is an hour old; a refused one did not count
    assert TestLimit.take(key, 4600) == :ok
    assert TestLimit.take(key, 4600) == {:error, 1}
    assert TestLimit.take(Ecto.UUID.generate(), 1005) == :ok
  end
end
