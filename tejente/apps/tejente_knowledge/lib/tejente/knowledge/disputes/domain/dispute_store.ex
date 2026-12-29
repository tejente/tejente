defmodule Tejente.Knowledge.Disputes.Domain.DisputeStore do
  @moduledoc """
  Disputes (ADR-006). Reads with a `Tx` lock the rows (ADR-017).
  """
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type dispute :: Tejente.Knowledge.Disputes.Domain.Dispute.t()

  @doc "The dispute, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: dispute() | nil

  @doc "The disputes of `ids`, unknown ids skipped, in no order (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [dispute()]

  @doc "Open disputes where the claim is the target or the `against` claim."
  @callback find_open_involving(Tx.reader(), claim_id :: String.t()) :: [dispute()]

  @doc "Open disputes where any of the claims is the target or the `against` claim, in creation order."
  @callback find_open_involving_any(Tx.reader(), claim_ids :: [String.t()]) :: [dispute()]

  @doc "The disputes, open or closed, where any of the claims is the target or the `against` claim."
  @callback involving(Tx.reader(), claim_ids :: [String.t()]) :: [dispute()]

  @doc "Open disputes past their deadline at `now` (escalation)."
  @callback list_due(Tx.reader(), now :: DateTime.t()) :: [dispute()]

  @doc "How many open disputes are about a claim of `area` (AR4)."
  @callback count_open_in(Tx.reader(), area :: String.t()) :: non_neg_integer()

  @doc "Stores or replaces the dispute."
  @callback save(Tx.t(), dispute()) :: :ok
end
