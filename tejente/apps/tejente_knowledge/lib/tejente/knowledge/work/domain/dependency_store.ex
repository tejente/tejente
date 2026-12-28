defmodule Tejente.Knowledge.Work.Domain.DependencyStore do
  @moduledoc """
  The dependencies between works (SPRINT-144), apart from them. A row is never deleted. Reads take no row
  locks: a row only changes under the lock of the area of the work that waits.
  """
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Work.Domain.Dependency

  @doc "Stores or replaces the dependency with that id."
  @callback save(Tx.t(), Dependency.t()) :: :ok

  @doc "Every dependency of the works, also the ones taken off, oldest first, in one read."
  @callback of_works(Tx.reader(), work_ids :: [String.t()]) :: [Dependency.t()]

  @doc "The dependencies that stand on the work, oldest first."
  @callback dependents(Tx.reader(), work_id :: String.t()) :: [Dependency.t()]

  @doc """
  Up to `limit` works, by id, with a dependency on any of `targets` that stands or still owes the notice
  that they are free.
  """
  @callback waiters(Tx.reader(), targets :: [String.t()], limit :: pos_integer()) :: [String.t()]

  @doc "Every `{work, depends_on}` that stands and can be reached from the works, in one read."
  @callback reachable(Tx.reader(), ids :: [String.t()]) :: [{String.t(), String.t()}]

  @doc """
  Up to `limit` works, by id, with something to tell or to clear: one that owes the notice that it is free and
  waits for nothing, or an `open` one with a dependency ended without being done that nobody was told of.
  """
  @callback due(Tx.reader(), limit :: pos_integer()) :: [String.t()]
end
