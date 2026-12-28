defmodule Tejente.Knowledge.Shared.Domain.Ports.OutboxStore do
  @moduledoc """
  Notices written with their effects, delivered later as one digest per
  recipient by `deliver_notices` (ADR-009). Not the framework
  event outbox.
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @type item :: %{
          id: String.t(),
          recipient: String.t(),
          event: map(),
          summary: String.t(),
          enqueued_at: DateTime.t(),
          about: String.t() | nil
        }

  @doc "Enqueues a notice in the transaction of its effects."
  @callback enqueue(Tx.t(), item()) :: :ok

  @doc "Pending notices, oldest first."
  @callback pending(Scope.t(), limit :: pos_integer()) :: [item()]

  @doc "The notices written for any of `events` (their ids), delivered or not: who was told (DE31)."
  @callback of_events(Scope.t(), events :: [String.t()]) :: [item()]

  @doc "Marks notices delivered."
  @callback mark_delivered(Scope.t(), ids :: [String.t()]) :: :ok
end
