defmodule Tejente.Knowledge.Pending.Domain.Tray do
  @moduledoc """
  The prepared tray of one agent key (PN12): whose it is and what its items were computed with, so they can
  be computed again without the key being there. A derived copy: the items are kept apart and can always be
  rebuilt from the tables.

  `ready` is false while it waits to be (re)built. `fingerprint` sums up what the items depend on besides the
  tables (who the actor is, what it may see and decide, what the key holds); `due_at` is the next instant at
  which they change by time alone, the earliest of `next_by_source`: that of each source held that waits for
  the clock, `nil` for one that waits for nothing (PF23). `next_by_source` is nil when the tray was last
  written by who does not keep it, and then every source is asked again.
  """
  @enforce_keys [:key_id, :actor_id, :key_name]
  defstruct [
    :key_id,
    :actor_id,
    :key_name,
    :ceiling,
    :fingerprint,
    :due_at,
    :verified_at,
    :next_by_source,
    available: [],
    permissions: [],
    ready: false
  ]

  @type t :: %__MODULE__{}

  @doc """
  Whether `due_at` has come since the tray was computed (PF12). An instant already past then does not count:
  computing the tray again would give the same one at every poll.
  """
  def came_due?(%__MODULE__{due_at: nil}, _now), do: false

  def came_due?(%__MODULE__{due_at: due, verified_at: built}, now),
    do:
      DateTime.compare(due, now) != :gt and
        (is_nil(built) or DateTime.compare(due, built) == :gt)
end
