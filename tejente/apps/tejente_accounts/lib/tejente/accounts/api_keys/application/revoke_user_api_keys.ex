defmodule Tejente.Accounts.ApiKeys.Application.RevokeUserApiKeys do
  @moduledoc """
  AUTH15: a reset may also disconnect the agents of the person. This revokes every key of the user, in
  every network, and answers how many were live. `input`: `actor` (holding `accounts.user.reset_password`
  or `reset_password_any`, which the web gives after checking who the admin is), `user_id`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Domain.ApiKey
  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Permissions
  alias Tejente.Shared.Authorization

  @limited Permissions.fetch!("accounts.user.reset_password")
  @any Permissions.fetch!("accounts.user.reset_password_any")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]),
         {:ok, id} <- UserId.new(input[:user_id]) do
      deps.transaction.run(fn -> revoke_all(deps, id) end)
    end
  end

  defp authorize(actor) do
    if Authorization.allowed?(actor, @limited) or Authorization.allowed?(actor, @any),
      do: :ok,
      else: {:error, {:forbidden, @limited}}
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
