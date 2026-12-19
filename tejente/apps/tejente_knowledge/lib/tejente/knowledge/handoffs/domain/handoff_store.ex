defmodule Tejente.Knowledge.Handoffs.Domain.HandoffStore do
  @moduledoc "Handoffs. Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type handoff :: Tejente.Knowledge.Handoffs.Domain.Handoff.t()

  @callback get(Tx.reader(), id :: String.t()) :: handoff() | nil
  @doc "Every handoff, in insertion order."
  @callback list(Tx.reader()) :: [handoff()]
  @callback save(Tx.t(), handoff()) :: :ok
  @doc "A handoff is not knowledge: expiring removes it."
  @callback delete(Tx.t(), id :: String.t()) :: :ok
end
