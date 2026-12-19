defmodule Tejente.Accounts.ApiKeys.Application.UpdateApiKey do
  @moduledoc """
  AU9, AU10: the logged-in owner edits an active key in the web. Never an agent: a key cannot
  widen itself or another. It never gets more than its owner holds, nor internal permissions.

  `input`: `actor`, `id` and any of `name`, `permissions`, `available_for_handoffs`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.ApiKeys.Application.AgentNames
  alias Tejente.Accounts.ApiKeys.Domain.{ApiKey, ApiKeyId, ApiKeyName}
  alias Tejente.Accounts.Users.Application.Roles
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    with %Actor{kind: :user} = actor <- input[:actor] || :anonymous,
         {:ok, id} <- ApiKeyId.new(input[:id]),
         {:ok, changes} <- changes(input, actor) do
      deps.transaction.run(fn -> update(deps, actor, id, changes) end)
    else
      {:error, _} = error -> error
      _ -> {:error, {:forbidden, "accounts.api_key.update"}}
    end
  end

  defp update(deps, actor, id, changes) do
    with %ApiKey{} = key <- deps.repository.search(id) || {:error, {:not_found, ApiKey, id.value}},
         :ok <- ApiKey.ensure_owner(key, actor.id),
         true <-
           ApiKey.active?(key, deps.clock.utc_now()) || {:error, {:key_not_editable, id.value}},
         {next, events} = ApiKey.update(key, changes),
         :ok <- AgentNames.unique(deps, next) do
      Tejente.Shared.UseCase.save_and_publish(deps, next, events)
    end
  end

  defp changes(input, actor) do
    Enum.reduce_while([:name, :permissions, :available_for_handoffs], {:ok, %{}}, fn field,
                                                                                     {:ok, acc} ->
      if Map.has_key?(input, field),
        do: change(field, input[field], actor, acc),
        else: {:cont, {:ok, acc}}
    end)
  end

  defp change(:name, raw, _actor, acc) do
    case ApiKeyName.new(raw) do
      {:ok, name} -> {:cont, {:ok, Map.put(acc, :name, name)}}
      error -> {:halt, error}
    end
  end

  defp change(:available_for_handoffs, value, _actor, acc) when is_boolean(value),
    do: {:cont, {:ok, Map.put(acc, :available_for_handoffs, value)}}

  defp change(:permissions, requested, actor, acc)
       when is_list(requested) and requested != [] do
    held =
      if actor.permissions == :all,
        do: MapSet.new(Roles.known_permissions()),
        else: actor.permissions

    internal = Roles.internal_permissions()

    case Enum.reject(requested, &(&1 in held and &1 not in internal)) do
      [] -> {:cont, {:ok, Map.put(acc, :permissions, requested)}}
      refused -> {:halt, {:error, {:permissions_not_held, refused}}}
    end
  end

  defp change(:permissions, _requested, _actor, _acc),
    do: {:halt, {:error, {:permissions_not_held, []}}}

  defp change(field, _value, _actor, _acc), do: {:halt, {:error, {:invalid, ApiKey, field}}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.ApiKeys)
end
