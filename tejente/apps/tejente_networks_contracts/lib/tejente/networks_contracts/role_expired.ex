defmodule Tejente.NetworksContracts.RoleExpired do
  @moduledoc """
  A role assignment reached its `until` and the expiry process closed it (SPRINT-030). Ids only; the end date
  and the reason are in the assignment history. Access stopped at `until` even if this process did not run.
  """
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id, :role_id, :actor_id]
  defstruct [:network_id, :role_id, :actor_id]

  @impl true
  def name, do: "networks.role.expired.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{
      "network_id" => e.network_id,
      "role_id" => e.role_id,
      "actor_id" => e.actor_id
    }

  @impl true
  def from_map(%{"network_id" => n, "role_id" => r, "actor_id" => a})
      when is_binary(n) and is_binary(r) and is_binary(a),
      do: {:ok, %__MODULE__{network_id: n, role_id: r, actor_id: a}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
