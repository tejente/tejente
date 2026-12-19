defmodule Tejente.AccountsContracts.UserRoleRevoked do
  @moduledoc "Published when a role is revoked from a user (AUTH3)."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:user_id, :role]
  defstruct [:user_id, :role]

  @impl true
  def name, do: "accounts.user.role_revoked.v1"

  @impl true
  def aggregate_id(%__MODULE__{user_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"user_id" => e.user_id, "role" => e.role}

  @impl true
  def from_map(%{"user_id" => user_id, "role" => role}),
    do: {:ok, %__MODULE__{user_id: user_id, role: role}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
