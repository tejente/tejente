defmodule Tejente.Knowledge.ExternalSystems.Domain.Delivery do
  @moduledoc """
  One notice to one system (ADR-142), with the facts of the event and never the case: it is composed when it
  is sent. `id` is the `webhook-id` of every attempt. `number` grows within its case, so a receiver can tell
  an older notice from a newer one.
  """

  defstruct [
    :id,
    :system_id,
    :case_id,
    :area,
    :event_id,
    :event,
    :stream,
    :number,
    :queued_at,
    :expires_at,
    :next_attempt_at,
    :lease_until,
    :tried_at,
    :finished_at,
    :result,
    :status,
    state: :waiting,
    attempts: 0
  ]

  @type state :: :waiting | :delivered | :dropped
  @type t :: %__MODULE__{}

  # the hours a notice is tried for
  @tried_hours 48

  @doc "A notice that waits, queued `at` the time of its event."
  @spec new(map()) :: t()
  def new(fields) do
    at = fields.at

    struct!(
      __MODULE__,
      fields
      |> Map.delete(:at)
      |> Map.merge(%{queued_at: at, next_attempt_at: at, expires_at: expires_at(at)})
    )
  end

  @doc "Until when what is queued, or sent again, `at` a time is tried."
  @spec expires_at(DateTime.t()) :: DateTime.t()
  def expires_at(at), do: DateTime.add(at, @tried_hours, :hour)
end
