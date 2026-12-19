defmodule Tejente.KnowledgeContracts.AreaRetirementConfirmed do
  @moduledoc "Published by the core when an area being retired is empty (AR4): `networks` removes it and reserves its id."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id, :area_id]
  defstruct [:network_id, :area_id]

  @impl true
  def name, do: "knowledge.area_retirement.confirmed.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"network_id" => e.network_id, "area_id" => e.area_id}

  @impl true
  def from_map(%{"network_id" => n, "area_id" => a}) when is_binary(n) and is_binary(a),
    do: {:ok, %__MODULE__{network_id: n, area_id: a}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
