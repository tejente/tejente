defmodule Tejente.Networks.Roles.Infrastructure.Persistence.HistorySchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key false
  schema "role_history" do
    field :network_id, :string, primary_key: true
    field :id, :id, primary_key: true, autogenerate: false, read_after_writes: true
    field :role_id, :string
    field :actor_id, :string
    field :action, :string
    field :reason, :string
    field :changes, :map
    field :request_id, :string
    field :at, :utc_datetime_usec
  end
end
