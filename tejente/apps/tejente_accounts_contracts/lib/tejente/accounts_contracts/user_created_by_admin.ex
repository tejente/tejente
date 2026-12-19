defmodule Tejente.AccountsContracts.UserCreatedByAdmin do
  @moduledoc "Published when an admin creates an account with a temporary password (AUTH14). Ids only: never the password, temporary or not."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:user_id, :by]
  defstruct [:user_id, :by]

  @impl true
  def name, do: "accounts.user.created_by_admin.v1"

  @impl true
  def aggregate_id(%__MODULE__{user_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"user_id" => e.user_id, "by" => e.by}

  @impl true
  def from_map(%{"user_id" => user_id, "by" => by}),
    do: {:ok, %__MODULE__{user_id: user_id, by: by}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
