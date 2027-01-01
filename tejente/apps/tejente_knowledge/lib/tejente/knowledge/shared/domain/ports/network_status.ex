defmodule Tejente.Knowledge.Shared.Domain.Ports.NetworkStatus do
  @moduledoc """
  The status of the scope's network as Knowledge knows it (ADR-031, TN5): a
  local projection of the `networks` context, fed by its integration events.
  Knowledge never calls the networks context.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type status :: :active | :suspended | :deleted | :importing

  @doc """
  The current status; a network Knowledge never heard of is `:active` until told otherwise. One being imported
  (ADR-158) is `:importing`: for its members it does not exist.
  """
  @callback status(Scope.t()) :: status()

  @doc """
  The index still being rebuilt after an import (ADR-158): `"words"`, `"meaning"` or nil when there is none.
  """
  @callback indexing(Scope.t()) :: String.t() | nil

  @doc """
  Records a new status. `:deleted` is recorded once every write under way has ended, and from then on none is
  accepted (TN13).
  """
  @callback record(Scope.t(), status()) :: :ok

  @doc """
  The networks that are `:active` now, sorted: whom the scheduler runs for
  (TN11). Instance-wide: the scope only selects the adapter instance.
  """
  @callback active_networks(Scope.t()) :: [String.t()]
end
