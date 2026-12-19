defmodule Tejente.NetworksContracts.MemberRemoved do
  @moduledoc "Published when a member leaves a network (MB3): the knowledge context drops their subscriptions. Ids only."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id, :actor_id]
  defstruct [:network_id, :actor_id]

  @impl true
  def name, do: "networks.member.removed.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"network_id" => e.network_id, "actor_id" => e.actor_id}

  @impl true
  def from_map(%{"network_id" => network_id, "actor_id" => actor_id})
      when is_binary(network_id) and is_binary(actor_id),
      do: {:ok, %__MODULE__{network_id: network_id, actor_id: actor_id}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
