defmodule Tejente.AccountsContracts.UserDeleted do
  @moduledoc "Published when an account is deleted with everything of it (OR15). Ids only: no personal data in the outbox."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:user_id]
  defstruct [:user_id]

  @impl true
  def name, do: "accounts.user.deleted.v1"

  @impl true
  def aggregate_id(%__MODULE__{user_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"user_id" => e.user_id}

  @impl true
  def from_map(%{"user_id" => user_id}), do: {:ok, %__MODULE__{user_id: user_id}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
