defmodule Tejente.Accounts.ApiKeys.Application.FindActorByApiKey do
  @moduledoc """
  AUTH7: `Authorization: Bearer ak_…` → an agent actor (API, MCP or any HTTP
  transport). Its permissions are the key's, capped by the owner's **current**
  roles: revoking a role from the owner also narrows their keys, except for what an admin of the network adds
  without a role (`Roles.network_admin_permissions/0`), which its use case checks. A `full` key has no list: it gets what
  the owner holds now, without internal or instance-level permissions (AK1).
  Every failure is the same `:invalid_api_key`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Domain.ApiKey
  alias Tejente.Accounts.Users.Application.Roles

  # last_used_at is written at most once per minute and key
  @touch_every_seconds 60

  @impl true
  def run(input, deps \\ deps()) do
    now = deps.clock.utc_now()

    with {:ok, {prefix, secret}} <- ApiKey.parse_token(input[:token]),
         %ApiKey{} = key <- deps.repository.search_by_prefix(prefix),
         true <- ApiKey.usable?(key, secret, now),
         %{} = owner <- deps.users.search(key.owner_id) do
      touch(deps, key, now)
      {:ok, actor(key, owner)}
    else
      _ -> {:error, :invalid_api_key}
    end
  end

  @doc false
  # The agent a live key is: also what `CheckAgentKey` answers.
  def actor(key, owner) do
    actor =
      Tejente.Shared.Actor.agent(
        key.id.value,
        key.owner_id.value,
        cap(key, owner),
        key.network_id
      )

    %{actor | label: key.name.value}
  end

  # AK1: a full key follows its owner: resolved now, never stored
  defp cap(%{full: true}, owner), do: Roles.full_permissions(owner.roles)

  defp cap(key, owner) do
    case Roles.effective_permissions(owner.roles) do
      :all ->
        key.permissions

      held ->
        Enum.filter(key.permissions, &(&1 in held or &1 in Roles.network_admin_permissions()))
    end
  end

  defp touch(deps, key, now) do
    if is_nil(key.last_used_at) or DateTime.diff(now, key.last_used_at) >= @touch_every_seconds,
      do: deps.repository.touch(key.id, now)
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end
