defmodule Tejente.Accounts.ApiKeys.Application.ListNetworkApiKeys do
  @moduledoc """
  AG1: the live keys (neither revoked nor expired) of one network, whoever owns them, newest first, for the
  admin of that network. `input`: `actor` (holding `accounts.api_key.manage_network`, which the web gives after
  checking the membership flag) and `network`. Never the secret or its hash (`ApiKeyResponse`).
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Application.{ApiKeyResponse, Permissions}
  alias Tejente.Accounts.ApiKeys.Domain.ApiKey

  @permission Permissions.fetch!("accounts.api_key.manage_network")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission) do
      now = deps.clock.utc_now()

      keys =
        input[:network]
        |> deps.repository.list_by_network()
        |> Enum.filter(&ApiKey.active?(&1, now))
        |> Enum.sort_by(& &1.inserted_at, {:desc, DateTime})
        |> Enum.map(&ApiKeyResponse.from/1)

      {:ok, keys}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end
