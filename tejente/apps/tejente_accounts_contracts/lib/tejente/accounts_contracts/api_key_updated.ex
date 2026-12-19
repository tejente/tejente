defmodule Tejente.AccountsContracts.ApiKeyUpdated do
  @moduledoc "Published when the owner edits an API key (AU11): what was added and removed."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:api_key_id, :owner_id, :permissions_added, :permissions_removed]
  defstruct [:api_key_id, :owner_id, :permissions_added, :permissions_removed]

  @impl true
  def name, do: "accounts.api_key.updated.v1"

  @impl true
  def aggregate_id(%__MODULE__{api_key_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{
      "api_key_id" => e.api_key_id,
      "owner_id" => e.owner_id,
      "permissions_added" => e.permissions_added,
      "permissions_removed" => e.permissions_removed
    }

  @impl true
  def from_map(%{
        "api_key_id" => id,
        "owner_id" => owner_id,
        "permissions_added" => added,
        "permissions_removed" => removed
      }),
      do:
        {:ok,
         %__MODULE__{
           api_key_id: id,
           owner_id: owner_id,
           permissions_added: added,
           permissions_removed: removed
         }}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
