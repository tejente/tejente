defmodule Tejente.Knowledge.Shared.Domain.Ports.UnitOfWork do
  @moduledoc """
  The only way to run a write (ADR-004/005, ADR-031): one transaction for the
  scope's network, advisory locks on `{network_id, area}` taken in sorted order,
  `SET LOCAL app.network_id`. Returns what `work` returns; an exception raised
  by `work` (a `DomainError`, `CascadeScopeChanged`…) rolls everything back and
  is re-raised. No external call may happen
  inside `work` (ADR-009).
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @doc "Runs `work` holding the lock of one area."
  @callback in_area(Scope.t(), area :: String.t(), work :: (Tx.t() -> result)) :: result
            when result: term()

  @doc "Runs `work` holding the locks of several areas (cascades, graph lock `_graph`)."
  @callback in_areas(Scope.t(), areas :: [String.t()], work :: (Tx.t() -> result)) :: result
            when result: term()
end
