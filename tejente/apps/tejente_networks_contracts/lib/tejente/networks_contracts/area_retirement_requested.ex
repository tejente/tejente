defmodule Tejente.NetworksContracts.AreaRetirementRequested do
  @moduledoc "Published when a network admin asks to retire an area (AR4): the core checks that it is empty and answers. Ids only."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id, :area_id, :actor_id]
  defstruct [:network_id, :area_id, :actor_id]

  @impl true
  def name, do: "networks.area_retirement.requested.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{"network_id" => e.network_id, "area_id" => e.area_id, "actor_id" => e.actor_id}

  @impl true
  def from_map(%{"network_id" => n, "area_id" => a, "actor_id" => who})
      when is_binary(n) and is_binary(a) and is_binary(who),
      do: {:ok, %__MODULE__{network_id: n, area_id: a, actor_id: who}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
