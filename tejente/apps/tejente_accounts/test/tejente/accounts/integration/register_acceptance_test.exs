defmodule Tejente.Accounts.Integration.RegisterAcceptanceTest do
  @moduledoc "LT12: an account and its acceptance are stored together or not at all, on the real tables."
  use Tejente.Accounts.Test.DataCase, async: false

  alias Tejente.Accounts.Test.Mothers
  alias Tejente.Accounts.Users.Application.RegisterUser

  @shown %{number: nil, hash: String.duplicate("b", 64), locale: "es"}

  defp count(table, column, id) do
    %{rows: [[count]]} =
      Repo.query!("SELECT count(*) FROM accounts.#{table} WHERE #{column} = $1", [
        Ecto.UUID.dump!(id)
      ])

    count
  end

  test "LT12 the account is stored with what it accepted" do
    input = Mothers.register_input(acceptance: @shown)
    assert :ok = RegisterUser.run(input)

    assert %{rows: [[nil, hash, "es", %NaiveDateTime{}]]} =
             Repo.query!(
               "SELECT number, hash, locale, accepted_at FROM accounts.legal_acceptances WHERE user_id = $1",
               [Ecto.UUID.dump!(input.id)]
             )

    assert hash == @shown.hash
  end

  test "LT12 without an acceptance the account is created, with none" do
    input = Mothers.register_input()
    assert :ok = RegisterUser.run(input)
    assert count("users", "id", input.id) == 1
    assert count("legal_acceptances", "user_id", input.id) == 0
  end

  test "LT12 if the acceptance cannot be stored there is no account" do
    # the database refuses it: an acceptance has a hash
    input = Mothers.register_input(acceptance: %{@shown | hash: nil})

    assert_raise Postgrex.Error, fn -> RegisterUser.run(input) end
    assert count("users", "id", input.id) == 0
  end
end
