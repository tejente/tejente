defmodule Tejente.NetworksContracts.RoleGranted do
  @moduledoc """
  A network admin granted a role to a member (SPRINT-030). Ids only: the reason, the end date and who granted
  it live in the assignment history (`role_assignment_history`); `by` is the actor id of who granted it.
  """
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id, :role_id, :actor_id, :by]
  defstruct [:network_id, :role_id, :actor_id, :by]

  @impl true
  def name, do: "networks.role.granted.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{
      "network_id" => e.network_id,
      "role_id" => e.role_id,
      "actor_id" => e.actor_id,
      "by" => e.by
    }

  @impl true
  def from_map(%{"network_id" => n, "role_id" => r, "actor_id" => a, "by" => by})
      when is_binary(n) and is_binary(r) and is_binary(a) and is_binary(by),
      do: {:ok, %__MODULE__{network_id: n, role_id: r, actor_id: a, by: by}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
