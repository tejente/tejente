defmodule Tejente.Accounts.Users.Application.FindEmails do
  @moduledoc """
  The e-mails of some accounts, for the composition root: the member directory of a network that
  shows them and the document notices (MB7, CU12). Internal: only the system actor runs it, so no
  role and no API key can turn ids into addresses.

  `input`: `actor`, `user_ids`. Returns `{:ok, %{user_id => email}}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Permissions
  alias Tejente.Accounts.Users.Domain.Email

  @permission Permissions.fetch!("accounts.user.read_email")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission) do
      users = deps.repository.search_many(Enum.flat_map(input[:user_ids] || [], &user_id/1))
      {:ok, Map.new(users, &{UserId.value(&1.id), Email.value(&1.email)})}
    end
  end

  defp user_id(value) do
    case UserId.new(value) do
      {:ok, id} -> [id]
      _ -> []
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
