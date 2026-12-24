defmodule Tejente.Networks.Settings.Infrastructure.Persistence.AiKeySchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key {:network_id, :string, autogenerate: false}
  schema "ai_keys" do
    field :secret, :binary, redact: true
    field :last4, :string
    field :failed_at, :utc_datetime_usec
    field :failure, :string
    field :updated_at, :utc_datetime_usec
  end
end
