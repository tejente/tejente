defmodule Tejente.Networks.Memberships.Infrastructure.Persistence.AssignmentHistorySchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key false
  schema "role_assignment_history" do
    field :network_id, :string, primary_key: true
    field :id, :id, primary_key: true, autogenerate: false, read_after_writes: true
    field :actor_id, :string
    field :role_id, :string
    field :action, :string
    field :by, :string
    field :reason, :string
    field :until, :utc_datetime_usec
    field :request_id, :string
    field :at, :utc_datetime_usec
  end
end
