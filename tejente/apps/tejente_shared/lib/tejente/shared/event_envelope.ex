defmodule Tejente.Shared.EventEnvelope do
  @moduledoc "A delivered event plus the metadata the bus attached when publishing."
  @enforce_keys [:id, :name, :aggregate_id, :occurred_on, :event]
  defstruct [:id, :name, :aggregate_id, :occurred_on, :event]

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          aggregate_id: String.t(),
          occurred_on: DateTime.t(),
          event: struct()
        }
end
