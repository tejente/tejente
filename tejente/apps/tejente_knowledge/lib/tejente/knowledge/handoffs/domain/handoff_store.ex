defmodule Tejente.Knowledge.Handoffs.Domain.HandoffStore do
  @moduledoc "Handoffs. Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type handoff :: Tejente.Knowledge.Handoffs.Domain.Handoff.t()

  @callback get(Tx.reader(), id :: String.t()) :: handoff() | nil
  @doc "Handoffs in the order of `ids`, unknown ids skipped (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [handoff()]
  @doc "Every handoff, in insertion order."
  @callback list(Tx.reader()) :: [handoff()]
  @doc """
  Handoffs in insertion order: sent by or for any of `sides` (members or roles), with a message of `writer`, or
  ended at `ended_by`. A filter that is left out is not applied.
  """
  @callback list(Tx.reader(), %{
              optional(:sides) => [String.t()],
              optional(:writer) => String.t(),
              optional(:ended_by) => DateTime.t()
            }) :: [handoff()]
  @callback save(Tx.t(), handoff()) :: :ok
  @doc "A handoff is not knowledge: expiring removes it."
  @callback delete(Tx.t(), id :: String.t()) :: :ok
end
