defmodule Tejente.AccountsContracts.PasswordRecovered do
  @moduledoc "Published when a person who forgot their password chooses a new one through the link sent to their e-mail (PWR5). Ids only: never the link, the token or the password."
  use Tejente.Shared.DomainEvent

  @enforce_keys [:user_id]
  defstruct [:user_id]

  @impl true
  def name, do: "accounts.user.password_recovered.v1"

  @impl true
  def aggregate_id(%__MODULE__{user_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e), do: %{"user_id" => e.user_id}

  @impl true
  def from_map(%{"user_id" => user_id}), do: {:ok, %__MODULE__{user_id: user_id}}
  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
