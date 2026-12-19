defmodule Tejente.Knowledge.Disputes.Domain.Dispute do
  @moduledoc "A signal that a claim is doubtful, contradicts another or is a duplicate (ADR-006)."
  defstruct [
    :id,
    :claim,
    :against,
    :type,
    :previous_state,
    :against_previous_state,
    :escalates_at,
    reasons: [],
    reporters: [],
    escalation_level: 0,
    open: true
  ]

  @type dispute_type :: :contradiction | :doubtful | :duplicate
  @type t :: %__MODULE__{}
end
