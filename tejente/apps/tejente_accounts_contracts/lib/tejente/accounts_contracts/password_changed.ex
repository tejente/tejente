defmodule Tejente.AccountsContracts.PasswordChanged do
  @moduledoc "Published when a person chooses a new password, their own or replacing a temporary one (AUTH12, AUTH13). Ids only: never the password, temporary or not."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:user_id, :forced]
  defstruct [:user_id, :forced]

  @impl true
  def name, do: "accounts.user.password_changed.v1"

  @impl true
  def aggregate_id(%__MODULE__{user_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"user_id" => e.user_id, "forced" => e.forced}

  @impl true
  def from_map(%{"user_id" => user_id, "forced" => forced}),
    do: {:ok, %__MODULE__{user_id: user_id, forced: forced}}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
