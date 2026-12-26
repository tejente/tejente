defmodule Tejente.Accounts.ApiKeys.Application.RevokeUserApiKeys do
  @moduledoc """
  AUTH15: a reset may also disconnect the agents of the person. This revokes every key of the user, in
  every network, and answers how many were live. `input`: `actor` (holding `accounts.user.reset_password`,
  which the web gives after checking who the admin is), `user_id`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Domain.ApiKey
  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Permissions
  alias Tejente.Shared.Authorization

  @limited Permissions.fetch!("accounts.user.reset_password")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @limited),
         {:ok, id} <- UserId.new(input[:user_id]) do
      deps.transaction.run(fn -> revoke_all(deps, id) end)
    end
  end

  defp revoke_all(deps, id) do
    now = deps.clock.utc_now()
    live = deps.repository.list_by_owner(id, nil) |> Enum.filter(&is_nil(&1.revoked_at))

    Enum.reduce_while(live, {:ok, 0}, fn key, {:ok, count} ->
      {revoked, events} = ApiKey.revoke(key, now)

      case Tejente.Shared.UseCase.save_and_publish(deps, revoked, events) do
        :ok -> {:cont, {:ok, count + 1}}
        error -> {:halt, error}
      end
    end)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end
