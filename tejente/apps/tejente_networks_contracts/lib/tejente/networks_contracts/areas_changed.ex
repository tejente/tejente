defmodule Tejente.NetworksContracts.AreasChanged do
  @moduledoc """
  Published when a network admin changes an area (AR2, AR3): `change` is `created`, `updated` or `retired`.
  The core records it in the area's history. Ids only: never the policy itself.
  """
  use Tejente.Shared.DomainEvent

  @changes ~w(created updated retired)

  @enforce_keys [:network_id, :area_id, :change, :actor_id]
  defstruct [:network_id, :area_id, :change, :actor_id]

  @impl true
  def name, do: "networks.areas.changed.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{
      "network_id" => e.network_id,
      "area_id" => e.area_id,
      "change" => e.change,
      "actor_id" => e.actor_id
    }

  @impl true
  def from_map(%{"network_id" => n, "area_id" => a, "change" => c, "actor_id" => who})
      when is_binary(n) and is_binary(a) and c in @changes and is_binary(who),
      do: {:ok, %__MODULE__{network_id: n, area_id: a, change: c, actor_id: who}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
