defmodule Tejente.AccountsContracts.ApiKeyCreated do
  @moduledoc "Published when a user creates an API key for an agent (AUTH5). Never carries the secret."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:api_key_id, :owner_id, :permissions]
  defstruct [:api_key_id, :owner_id, :permissions, :network_id]

  @impl true
  def name, do: "accounts.api_key.created.v1"

  @impl true
  def aggregate_id(%__MODULE__{api_key_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{
      "api_key_id" => e.api_key_id,
      "owner_id" => e.owner_id,
      "permissions" => e.permissions,
      "network_id" => e.network_id
    }

  @impl true
  def from_map(
        %{
          "api_key_id" => api_key_id,
          "owner_id" => owner_id,
          "permissions" => permissions
        } = map
      ),
      do:
        {:ok,
         %__MODULE__{
           api_key_id: api_key_id,
           owner_id: owner_id,
           permissions: permissions,
           network_id: map["network_id"]
         }}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
