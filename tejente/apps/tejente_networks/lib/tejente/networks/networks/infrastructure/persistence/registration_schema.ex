defmodule Tejente.Networks.Networks.Infrastructure.Persistence.RegistrationSchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key {:id, :string, autogenerate: false}
  schema "registration" do
    field :open, :boolean
    field :max_networks, :integer
    field :invitations_per_day, :integer
    field :storage_mb, :integer
    field :days, :integer
    field :ai_monthly_cap_usd, :decimal
    field :updated_at, :utc_datetime_usec
  end
end
