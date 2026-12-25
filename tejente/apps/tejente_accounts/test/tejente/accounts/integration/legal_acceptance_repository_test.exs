defmodule Tejente.Accounts.Integration.LegalAcceptanceRepositoryTest do
  use Tejente.Accounts.Test.DataCase, async: false

  use Tejente.Accounts.Test.LegalAcceptanceContract,
    repository: Tejente.Accounts.LegalTexts.Infrastructure.Persistence.EctoAcceptanceRepository

  alias Tejente.Accounts.Test.Mothers
  alias Tejente.Accounts.Users.Application.RegisterUser

  defp account(roles) do
    input = Mothers.register_input()
    :ok = RegisterUser.run(input)

    Repo.query!("UPDATE accounts.users SET roles = $2 WHERE id = $1", [
      Ecto.UUID.dump!(input.id),
      roles
    ])

    input.id
  end

  defp publish(number) do
    Repo.query!(
      "INSERT INTO accounts.legal_publications (number, operator_name, operator_contact, terms_en, " <>
        "privacy_en, published_by, published_at) VALUES ($1, 'E', 'l@e.example', 't', 'p', $2, now())",
      [number, Ecto.UUID.bingenerate()]
    )
  end
end
