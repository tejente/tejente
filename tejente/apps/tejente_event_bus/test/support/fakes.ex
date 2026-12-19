defmodule Tejente.EventBus.Test.SomethingHappened do
  @moduledoc false
  use Tejente.Shared.DomainEvent
  defstruct [:id, :value]

  @impl true
  def name, do: "test.something.happened.v1"
  @impl true
  def aggregate_id(%__MODULE__{id: id}), do: id
  @impl true
  def to_map(%__MODULE__{} = e), do: %{"id" => e.id, "value" => e.value}
  @impl true
  def from_map(%{"id" => id, "value" => value}), do: {:ok, %__MODULE__{id: id, value: value}}
end

defmodule Tejente.EventBus.Test.Boom do
  @moduledoc false
  use Tejente.Shared.DomainEvent
  defstruct [:id]

  @impl true
  def name, do: "test.boom.v1"
  @impl true
  def aggregate_id(%__MODULE__{id: id}), do: id
  @impl true
  def to_map(%__MODULE__{id: id}), do: %{"id" => id}
  @impl true
  def from_map(%{"id" => id}), do: {:ok, %__MODULE__{id: id}}
end

defmodule Tejente.EventBus.Test.Nobody do
  @moduledoc "An event without subscribers."
  use Tejente.Shared.DomainEvent
  defstruct [:id]

  @impl true
  def name, do: "test.nobody.v1"
  @impl true
  def aggregate_id(%__MODULE__{id: id}), do: id
  @impl true
  def to_map(%__MODULE__{id: id}), do: %{"id" => id}
  @impl true
  def from_map(%{"id" => id}), do: {:ok, %__MODULE__{id: id}}
end

defmodule Tejente.EventBus.Test.Notify do
  @moduledoc false
  def handled(name, event),
    do:
      send(Application.get_env(:tejente_event_bus, :test_pid) || self(), {:handled, name, event})
end

defmodule Tejente.EventBus.Test.RecordingSubscriber do
  @moduledoc false
  use Tejente.Shared.EventSubscriber
  @impl true
  def name, do: "test.recording"
  @impl true
  def subscribed_to, do: [Tejente.EventBus.Test.SomethingHappened]
  @impl true
  def handle(event) do
    Tejente.EventBus.Test.Notify.handled(name(), event)
    :ok
  end
end

defmodule Tejente.EventBus.Test.FailingSubscriber do
  @moduledoc false
  use Tejente.Shared.EventSubscriber
  @impl true
  def name, do: "test.failing"
  @impl true
  def subscribed_to, do: [Tejente.EventBus.Test.SomethingHappened]
  @impl true
  def handle(_event), do: {:error, :nope}
end

defmodule Tejente.EventBus.Test.RaisingSubscriber do
  @moduledoc false
  use Tejente.Shared.EventSubscriber
  @impl true
  def name, do: "test.raising"
  @impl true
  def subscribed_to, do: [Tejente.EventBus.Test.Boom]
  @impl true
  def handle(_event), do: raise("kaboom")
end

defmodule Tejente.EventBus.Test.Outbox do
  @moduledoc false
  use Tejente.EventBus.Outbox,
    otp_app: :tejente_event_bus,
    repo: Tejente.EventBus.TestRepo,
    prefix: "event_bus_test"
end

defmodule Tejente.EventBus.Test.DriftingSchema do
  @moduledoc "Schema that no longer matches its table (drift check fixture)."
  use Ecto.Schema

  @schema_prefix "event_bus_test"
  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "domain_events" do
    field :name, :integer
    field :renamed_away, :string
  end
end

defmodule Tejente.EventBus.Test.GhostSchema do
  @moduledoc "Schema whose table was never created (drift check fixture)."
  use Ecto.Schema

  schema "ghosts" do
    field :name, :string
  end
end
