defmodule Tejente.Accounts.LegalTexts.InMemoryAcceptanceRepositoryTest do
  use ExUnit.Case, async: true

  use Tejente.Accounts.Test.LegalAcceptanceContract,
    repository: Tejente.Accounts.Test.InMemoryAcceptanceRepository

  alias Tejente.Accounts.Test.{
    Deps,
    InMemoryPublicationRepository,
    InMemoryUserRepository,
    Mothers
  }

  defp account(roles) do
    %{id: id} = Mothers.registered_user([], Deps.users())
    {:ok, user_id} = Tejente.Accounts.Shared.Domain.UserId.new(id)
    user = InMemoryUserRepository.search(user_id)
    :ok = InMemoryUserRepository.save_roles(%{user | roles: roles})
    id
  end

  defp publish(number) do
    :ok =
      InMemoryPublicationRepository.insert(%{
        number: number,
        published_by: "x",
        published_at: nil
      })
  end
end
