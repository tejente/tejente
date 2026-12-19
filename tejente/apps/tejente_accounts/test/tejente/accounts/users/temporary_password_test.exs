defmodule Tejente.Accounts.Users.TemporaryPasswordTest do
  # AUTH14: the temporary password is four words of a list of 1,024 and three digits (about 50 bits).
  use ExUnit.Case, async: true

  alias Tejente.Accounts.Users.Domain.Password
  alias Tejente.Accounts.Users.Infrastructure.WordPasswordGenerator

  test "AUTH14 the list has 1,024 different lower-case words" do
    words = WordPasswordGenerator.words()

    assert length(words) == 1024
    assert length(Enum.uniq(words)) == 1024
    assert Enum.all?(words, &(&1 =~ ~r/^[a-z]{4,7}$/))
  end

  test "AUTH14 a password is four words and three digits, and is a valid password" do
    for _ <- 1..50 do
      password = WordPasswordGenerator.generate()

      assert password =~ ~r/^([a-z]{4,7}-){4}\d{3}$/
      assert {:ok, _} = Password.new(password)

      [w1, w2, w3, w4 | _] = String.split(password, "-")
      assert Enum.all?([w1, w2, w3, w4], &(&1 in WordPasswordGenerator.words()))
    end
  end

  test "AUTH14 two passwords are not the same" do
    passwords = for _ <- 1..200, do: WordPasswordGenerator.generate()
    assert length(Enum.uniq(passwords)) == 200
  end
end
