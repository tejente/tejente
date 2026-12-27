defmodule Tejente.Networks.Settings.Infrastructure.Persistence.AiCreditSchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key {:network_id, :string, autogenerate: false}
  schema "network_ai_credits" do
    field :credit_usd, :decimal
    field :granted_at, :utc_datetime_usec
  end
end
