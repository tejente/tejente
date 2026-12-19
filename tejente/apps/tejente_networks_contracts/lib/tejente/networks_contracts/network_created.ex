defmodule Tejente.NetworksContracts.NetworkCreated do
  @moduledoc "Published when the instance admin creates a network (TN6)."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id, :name]
  defstruct [:network_id, :name]

  @impl true
  def name, do: "networks.network.created.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"network_id" => e.network_id, "name" => e.name}

  @impl true
  def from_map(%{"network_id" => network_id, "name" => name})
      when is_binary(network_id) and is_binary(name),
      do: {:ok, %__MODULE__{network_id: network_id, name: name}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
