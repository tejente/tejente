defmodule Tejente.Accounts.ApiKeys.Infrastructure.Persistence.ApiKeySchema do
  @moduledoc false
  use Ecto.Schema

  alias Tejente.Accounts.ApiKeys.Domain.ApiKey

  @fields [
    :id,
    :owner_id,
    :name,
    :prefix,
    :secret_hash,
    :permissions,
    :network_id,
    :expires_at,
    :revoked_at,
    :last_used_at,
    :inserted_at,
    :available_for_handoffs,
    :full
  ]

  @schema_prefix "accounts"
  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "api_keys" do
    field :owner_id, Ecto.UUID
    field :name, :string
    field :prefix, :string
    field :secret_hash, :binary, redact: true
    field :permissions, {:array, :string}
    field :network_id, :string
    field :expires_at, :utc_datetime_usec
    field :revoked_at, :utc_datetime_usec
    field :last_used_at, :utc_datetime_usec
    field :available_for_handoffs, :boolean, default: false
    # AK1; null (older rows) reads as false
    field :full, :boolean, default: false
    timestamps(type: :utc_datetime_usec)
  end

  def from_domain(%ApiKey{} = key), do: struct!(__MODULE__, ApiKey.to_primitives(key))

  def to_domain(%__MODULE__{} = row) do
    fields = Map.take(row, @fields)

    ApiKey.restore(%{
      fields
      | available_for_handoffs: fields.available_for_handoffs == true,
        full: fields.full == true
    })
  end
end
