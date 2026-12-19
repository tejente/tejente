defmodule Tejente.Knowledge.Shared.Domain.Ports.IdGenerator do
  @moduledoc """
  Ids that carry their kind as a prefix (`claim_…`, `gap_…`, `dispute_…`), so
  `decide` knows the target type (ADR-005). Kept although the
  framework lets callers choose ids: see MIGRATION-NOTES.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @doc "A new id with the prefix."
  @callback next(Scope.t(), prefix :: String.t()) :: String.t()
end
