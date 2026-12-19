defmodule Tejente.NetworksContracts.RoleArchived do
  @moduledoc "A network admin archived a role of the catalog (RP8). Ids only."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id, :role_id]
  defstruct [:network_id, :role_id]

  @impl true
  def name, do: "networks.role.archived.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"network_id" => e.network_id, "role_id" => e.role_id}

  @impl true
  def from_map(%{"network_id" => network_id, "role_id" => role_id})
      when is_binary(network_id) and is_binary(role_id),
      do: {:ok, %__MODULE__{network_id: network_id, role_id: role_id}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
