defmodule Tejente.Accounts.ApiKeys.Application.ListAgents do
  @moduledoc """
  AU12: the agents some people offer in a network, for the composition root (member directory and
  handoffs). Internal: only the system actor runs it.

  `input`: `actor`, `network`, `user_ids`. Returns `{:ok, %{user_id => [%{id, name}]}}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Application.Permissions
  alias Tejente.Accounts.ApiKeys.Domain.ApiKey
  alias Tejente.Accounts.Shared.Domain.UserId

  @permission Permissions.fetch!("accounts.api_key.list_agents")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission) do
      now = deps.clock.utc_now()
      ids = Enum.flat_map(input[:user_ids] || [], &user_id/1)

      agents =
        deps.repository.list_available(input[:network], ids)
        |> Enum.filter(&ApiKey.active?(&1, now))
        |> Enum.group_by(& &1.owner_id.value, &%{id: &1.id.value, name: &1.name.value})

      {:ok, agents}
    end
  end

  defp user_id(value) do
    case UserId.new(value) do
      {:ok, id} -> [id]
      _ -> []
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end
