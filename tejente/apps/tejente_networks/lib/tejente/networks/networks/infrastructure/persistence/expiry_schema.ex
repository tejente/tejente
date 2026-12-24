defmodule Tejente.Networks.Networks.Infrastructure.Persistence.ExpirySchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key {:network_id, :string, autogenerate: false}
  schema "network_expiries" do
    field :expires_at, :utc_datetime_usec
    field :set_at, :utc_datetime_usec
    field :week_notice_at, :utc_datetime_usec
    field :day_notice_at, :utc_datetime_usec
    field :failed_at, :utc_datetime_usec
  end
end
