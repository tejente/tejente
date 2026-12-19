defmodule Tejente.Networks.AdminLog.Infrastructure.Persistence.AdminLogSchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key false
  schema "admin_log" do
    field :network_id, :string, primary_key: true
    field :id, :id, primary_key: true, autogenerate: false, read_after_writes: true
    field :at, :utc_datetime_usec
    field :by, :string
    field :event, :string
    field :on, :string
    field :reason, :string
    field :detail, :map, default: %{}
    field :source_id, :string
  end
end
