defmodule Tejente.AccountsContracts.PasswordReset do
  @moduledoc "Published when an admin resets a password (AUTH15). Ids only: never the password, temporary or not."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:user_id, :by, :agents_revoked]
  defstruct [:user_id, :by, :agents_revoked]

  @impl true
  def name, do: "accounts.user.password_reset.v1"

  @impl true
  def aggregate_id(%__MODULE__{user_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{"user_id" => e.user_id, "by" => e.by, "agents_revoked" => e.agents_revoked}

  @impl true
  def from_map(%{"user_id" => user_id, "by" => by, "agents_revoked" => agents_revoked}),
    do: {:ok, %__MODULE__{user_id: user_id, by: by, agents_revoked: agents_revoked}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
