defmodule Tejente.Knowledge.ExternalSystems.Domain.Delivery do
  @moduledoc """
  One notice to one system (ADR-142), with the facts of the event and never the case: it is composed when it
  is sent. `id` is the `webhook-id` of every attempt. `number` grows within its case, so a receiver can tell
  an older notice from a newer one.

  The notice of a phase an external system does (ADR-143) also names the `work_id` and `visit` its links are
  for. Its code is of a `generation`, counts from `first_delivered_at` and may be ended (`code_ended_at`).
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
    :work_id,
    :visit,
    :first_delivered_at,
    :code_ended_at,
    :handed_off_at,
    :tell_after,
    generation: 0,
    state: :waiting,
    attempts: 0
  ]

  @type state :: :waiting | :delivered | :dropped
  @type t :: %__MODULE__{}

  # the hours a notice is tried for
  @tried_hours 48

  # the seconds waited after the first, second... failed attempt; then the last one for good
  @waits [60, 120, 300, 900, 1800, 3600, 7200, 14_400]

  # the last attempt is made this long before the end
  @last_before_end 60

  @type result ::
          :delivered
          | :http
          | :unreachable
          | :unreadable
          | :error
          | :expired
          | :disabled
          | :area

  # the results that say the system did not take what was sent
  @failures [:http, :unreachable, :unreadable, :error, :expired]

  # besides 5xx, the statuses that say "not now" and nothing of what was sent
  @not_now [408, 429]

  @doc """
  Whether that failure says the system was down (no connection, a timeout, 5xx, 429 or 408) and not that it
  answered this notice with a refusal.
  """
  @spec down?(result(), pos_integer() | nil) :: boolean()
  def down?(:unreachable, _status), do: true
  def down?(:http, status), do: status >= 500 or status in @not_now
  def down?(_result, _status), do: false

  @doc "The statuses below 500 that say a system is down."
  def not_now, do: @not_now

  @doc "The results a delivery can have."
  def results, do: [:delivered, :disabled, :area | @failures]

  @doc "The results after which the system is shown as failing."
  def failures, do: @failures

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

  @doc "Whether it carries the links of a phase."
  def phase?(%__MODULE__{work_id: work_id}), do: is_binary(work_id)

  @doc "The system answered 2xx to what was composed at `sent_at`."
  @spec delivered(t(), pos_integer(), DateTime.t(), DateTime.t() | nil) :: t()
  def delivered(%__MODULE__{} = delivery, status, at, sent_at \\ nil) do
    first = delivery.first_delivered_at || sent_at || at
    finish(%{delivery | first_delivered_at: first}, :delivered, :delivered, status, at)
  end

  @doc "Given up without being sent: `:disabled` or `:area`."
  @spec dropped(t(), :disabled | :area, DateTime.t()) :: t()
  def dropped(%__MODULE__{} = delivery, result, at),
    do: finish(delivery, :dropped, result, delivery.status, at)

  @doc """
  The attempt failed: tried again after a wait that grows, the last time just before the end, when it is
  dropped.
  """
  @spec failed(t(), result(), pos_integer() | nil, DateTime.t()) :: t()
  def failed(%__MODULE__{} = delivery, result, status, at) do
    wait = Enum.at(@waits, delivery.attempts - 1) || List.last(@waits)
    last = DateTime.add(delivery.expires_at, -@last_before_end, :second)

    next =
      cond do
        DateTime.compare(DateTime.add(at, wait, :second), last) != :gt ->
          DateTime.add(at, wait, :second)

        DateTime.compare(at, last) == :lt ->
          last

        true ->
          delivery.expires_at
      end

    %{delivery | result: result, status: status, next_attempt_at: next, lease_until: nil}
  end

  defp finish(delivery, state, result, status, at),
    do: %{
      delivery
      | state: state,
        result: result,
        status: status,
        finished_at: at,
        lease_until: nil
    }

  @doc "Queued once more, under the same id, to be tried from now for as long as a new one."
  @spec again(t(), DateTime.t()) :: t()
  def again(%__MODULE__{} = delivery, at),
    do: %{
      renewed(delivery)
      | state: :waiting,
        attempts: 0,
        result: nil,
        status: nil,
        finished_at: nil,
        lease_until: nil,
        next_attempt_at: at,
        expires_at: expires_at(at)
    }

  # a phase asked again gets a new code, which ends the one before (ADR-143)
  defp renewed(%{work_id: nil} = delivery), do: delivery

  defp renewed(delivery),
    do: %{
      delivery
      | generation: delivery.generation + 1,
        first_delivered_at: nil,
        code_ended_at: nil,
        handed_off_at: nil,
        tell_after: nil
    }

  @doc "Until when what is queued, or sent again, `at` a time is tried."
  @spec expires_at(DateTime.t()) :: DateTime.t()
  def expires_at(at), do: DateTime.add(at, @tried_hours, :hour)
end
