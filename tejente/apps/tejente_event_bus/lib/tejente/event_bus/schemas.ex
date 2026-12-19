defmodule Tejente.EventBus.Schemas.DomainEvent do
  @moduledoc false
  use Ecto.Schema

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "domain_events" do
    field :position, :integer, read_after_writes: true
    field :name, :string
    field :aggregate_id, :string
    field :payload, :map
    field :occurred_on, :utc_datetime_usec
  end
end

defmodule Tejente.EventBus.Schemas.Delivery do
  @moduledoc false
  use Ecto.Schema

  schema "event_deliveries" do
    field :event_id, Ecto.UUID
    field :subscriber, :string
    field :status, :string, default: "pending"
    field :attempts, :integer, default: 0
    field :next_attempt_at, :utc_datetime_usec
    field :locked_until, :utc_datetime_usec
    field :last_error, :string
    field :processed_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end
end
