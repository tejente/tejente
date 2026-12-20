defmodule Tejente.Accounts.ApiKeys.Application.CreateApiKey do
  @moduledoc """
  AUTH5: a logged-in user creates a key for an agent, scoped to one network, with
  a subset of their own permissions and never internal ones
  (`{:permissions_not_delegable, list}`). Returns the token once:
  `{:ok, %{id: id, token: "ak_…"}}`. `available_for_handoffs` (default false) offers it as a
  destination of handoffs from the start (AU12). `full: true` (AK1) makes a key that stores no list and acts
  with the owner's current permissions at every call (`Roles.full_permissions/1`).
  `admin_of` is the network the caller is an admin of, if any: in a custom key of that network they may also
  put `Roles.network_admin_permissions/0` (SS14).
  Agents cannot create keys (no key-minting chains). The network membership is
  checked at the web edge, which knows the `networks` context.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Application.AgentNames
  alias Tejente.Accounts.ApiKeys.Domain.{ApiKey, ApiKeyId, ApiKeyName}
  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Roles
  alias Tejente.Shared.Actor

  @max_days 365

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, owner_id} <- owner(input[:actor]),
         {:ok, network} <- network(input[:network]),
         {:ok, id} <- ApiKeyId.new(input[:id]),
         {:ok, name} <- ApiKeyName.new(input[:name]),
         full = input[:full] == true,
         added = added(input, network),
         {:ok, permissions} <- permissions(input[:permissions], input[:actor], full, added),
         {:ok, days} <- expires_in_days(Map.get(input, :expires_in_days, 90)) do
      now = deps.clock.utc_now()
      {prefix, secret, token} = ApiKey.generate_credentials()

      {key, events} =
        ApiKey.create(%{
          id: id,
          owner_id: owner_id,
          name: name,
          prefix: prefix,
          secret_hash: ApiKey.hash_secret(secret),
          permissions: permissions,
          full: full,
          network_id: network,
          expires_at: days && DateTime.add(now, days, :day),
          inserted_at: now,
          available_for_handoffs: input[:available_for_handoffs] == true
        })

      with :ok <- AgentNames.unique(deps, key),
           :ok <- Tejente.Shared.UseCase.commit(deps, key, events),
           do: {:ok, %{id: id.value, token: token}}
    end
  end

  defp owner(%Actor{kind: :user, id: id}), do: UserId.new(id)
  defp owner(_actor), do: {:error, {:forbidden, "accounts.api_key.create"}}

  defp network(value) when is_binary(value) do
    case String.trim(value) do
      "" -> {:error, {:invalid, ApiKey, :network}}
      network -> {:ok, network}
    end
  end

  defp network(_value), do: {:error, {:invalid, ApiKey, :network}}

  defp added(input, network),
    do: if(input[:admin_of] == network, do: Roles.network_admin_permissions(), else: [])

  # AK1: a full key stores no list; what it may do is resolved from its owner at every call
  defp permissions(_requested, _actor, true, _added), do: {:ok, []}

  defp permissions(requested, %Actor{permissions: held}, false, added)
       when is_list(requested) and requested != [] do
    allowed = if held == :all, do: MapSet.new(Roles.known_permissions()), else: held
    internal = Roles.internal_permissions()

    case Enum.reject(
           requested,
           &(Tejente.Shared.Permissions.valid?(&1) and (&1 in allowed or &1 in added))
         ) do
      [] ->
        case Enum.filter(requested, &(&1 in internal)) do
          [] -> {:ok, Enum.uniq(requested)}
          internal -> {:error, {:permissions_not_delegable, internal}}
        end

      invalid ->
        {:error, {:permissions_not_held, invalid}}
    end
  end

  defp permissions(_requested, _actor, false, _added), do: {:error, {:permissions_not_held, []}}

  defp expires_in_days(nil), do: {:ok, nil}
  defp expires_in_days(days) when is_integer(days) and days in 1..@max_days, do: {:ok, days}
  defp expires_in_days(_days), do: {:error, {:invalid, ApiKey, :expires_in_days}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end
