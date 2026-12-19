defmodule Tejente.Accounts.ApiKeys.Application.ListApiKeys do
  @moduledoc "AUTH5: the keys of the logged-in user in `network` (all of them when it is nil), newest first."
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Application.ApiKeyResponse
  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    case input[:actor] do
      %Actor{kind: :user, id: id} ->
        keys = deps.repository.list_by_owner(UserId.new!(id), input[:network])

        {:ok,
         keys
         |> Enum.sort_by(& &1.inserted_at, {:desc, DateTime})
         |> Enum.map(&ApiKeyResponse.from/1)}

      _ ->
        {:error, {:forbidden, "accounts.api_key.list"}}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end
