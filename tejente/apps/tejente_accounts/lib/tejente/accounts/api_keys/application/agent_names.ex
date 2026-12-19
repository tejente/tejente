defmodule Tejente.Accounts.ApiKeys.Application.AgentNames do
  @moduledoc false
  # AU12: two marked keys of one person in one network could not be told apart.
  alias Tejente.Accounts.ApiKeys.Domain.ApiKey

  def unique(deps, %ApiKey{available_for_handoffs: true} = key) do
    now = deps.clock.utc_now()
    name = String.downcase(key.name.value)

    taken? =
      deps.repository.list_available(key.network_id, [key.owner_id])
      |> Enum.any?(
        &(&1.id != key.id and ApiKey.active?(&1, now) and String.downcase(&1.name.value) == name)
      )

    if taken?, do: {:error, {:agent_name_taken, key.name.value}}, else: :ok
  end

  def unique(_deps, _key), do: :ok
end
