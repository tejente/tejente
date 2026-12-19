defmodule Tejente.AccountsContracts.ApiKeyRevoked do
  @moduledoc "Published when an API key is revoked (AUTH6)."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:api_key_id, :owner_id]
  defstruct [:api_key_id, :owner_id]

  @impl true
  def name, do: "accounts.api_key.revoked.v1"

  @impl true
  def aggregate_id(%__MODULE__{api_key_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"api_key_id" => e.api_key_id, "owner_id" => e.owner_id}

  @impl true
  def from_map(%{"api_key_id" => api_key_id, "owner_id" => owner_id}),
    do: {:ok, %__MODULE__{api_key_id: api_key_id, owner_id: owner_id}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
