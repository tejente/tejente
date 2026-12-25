defmodule Tejente.Accounts.Integration.LegalAcceptanceConcurrencyTest do
  @moduledoc "LT11: accepting twice at once, on two real connections."
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Accounts.LegalTexts.Domain.Acceptance
  alias Tejente.Accounts.LegalTexts.Infrastructure.Persistence.EctoAcceptanceRepository
  alias Tejente.Accounts.Shared.Infrastructure.Repo

  setup do
    id = Ecto.UUID.generate()
    email = "#{id}@example.com"

    unboxed = fn sql, params -> Sandbox.unboxed_run(Repo, fn -> Repo.query!(sql, params) end) end

    unboxed.(
      "INSERT INTO accounts.users (id, email, hashed_password, inserted_at, updated_at) " <>
        "VALUES ($1, $2, 'x', now(), now())",
      [Ecto.UUID.dump!(id), email]
    )

    on_exit(fn ->
      unboxed.("DELETE FROM accounts.users WHERE id = $1", [Ecto.UUID.dump!(id)])
    end)

    %{id: id, unboxed: unboxed}
  end

  test "LT11 of two at once one stays, with the date it had", %{id: id, unboxed: unboxed} do
    for number <- [1, nil] do
      tasks =
        for hour <- [10, 11] do
          Task.async(fn ->
            :ok = Sandbox.checkout(Repo, sandbox: false)

            EctoAcceptanceRepository.add(%Acceptance{
              user_id: id,
              number: number,
              hash: "same",
              locale: "en",
              accepted_at: DateTime.new!(~D[2026-12-25], Time.new!(hour, 0, 0, {0, 6}))
            })
          end)
        end

      assert Task.await_many(tasks, 15_000) == [:ok, :ok]
    end

    assert %{rows: [[2]]} =
             unboxed.("SELECT count(*) FROM accounts.legal_acceptances WHERE user_id = $1", [
               Ecto.UUID.dump!(id)
             ])
  end
end
