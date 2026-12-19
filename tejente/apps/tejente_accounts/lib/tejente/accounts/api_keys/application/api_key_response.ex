defmodule Tejente.Accounts.ApiKeys.Application.ApiKeyResponse do
  @moduledoc "What the owner may see of a key (never the secret or its hash)."
  alias Tejente.Accounts.ApiKeys.Domain.ApiKey

  @enforce_keys [:id, :owner_id, :name, :prefix, :permissions, :network_id]
  defstruct [
    :id,
    :owner_id,
    :name,
    :prefix,
    :permissions,
    :network_id,
    :expires_at,
    :revoked_at,
    :last_used_at,
    :inserted_at,
    available_for_handoffs: false,
    full: false
  ]

  @type t :: %__MODULE__{}

  @spec from(ApiKey.t()) :: t()
  def from(%ApiKey{} = key) do
    %__MODULE__{
      id: key.id.value,
      owner_id: key.owner_id.value,
      name: key.name.value,
      prefix: key.prefix,
      permissions: key.permissions,
      network_id: key.network_id,
      expires_at: key.expires_at,
      revoked_at: key.revoked_at,
      last_used_at: key.last_used_at,
      inserted_at: key.inserted_at,
      available_for_handoffs: key.available_for_handoffs,
      full: key.full
    }
  end
end
