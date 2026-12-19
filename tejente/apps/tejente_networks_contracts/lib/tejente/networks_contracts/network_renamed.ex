defmodule Tejente.NetworksContracts.NetworkRenamed do
  @moduledoc "The admin of a network changed its name (NS5). Ids only: the screens read the network again."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id]
  defstruct [:network_id]

  @impl true
  def name, do: "networks.network.renamed.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"network_id" => e.network_id}

  @impl true
  def from_map(%{"network_id" => network_id}) when is_binary(network_id),
    do: {:ok, %__MODULE__{network_id: network_id}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
