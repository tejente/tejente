defmodule Tejente.NetworksContracts.NetworkExpired do
  @moduledoc """
  Published, next to `NetworkDeleted`, when a network born from open registration ends on its date (OR14): `opened_by`
  is the account that created it. Ids only.
  """
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id, :opened_by]
  defstruct [:network_id, :opened_by]

  @impl true
  def name, do: "networks.network.expired.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"network_id" => e.network_id, "opened_by" => e.opened_by}

  @impl true
  def from_map(%{"network_id" => network_id, "opened_by" => opened_by})
      when is_binary(network_id) and is_binary(opened_by),
      do: {:ok, %__MODULE__{network_id: network_id, opened_by: opened_by}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
