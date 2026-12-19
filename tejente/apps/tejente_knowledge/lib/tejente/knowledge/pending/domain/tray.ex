defmodule Tejente.Knowledge.Pending.Domain.Tray do
  @moduledoc """
  The prepared tray of one agent key (PN12): whose it is and what its items were computed with, so they can
  be computed again without the key being there. A derived copy: the items are kept apart and can always be
  rebuilt from the tables.

  `ready` is false while it waits to be (re)built. `fingerprint` sums up what the items depend on besides the
  tables (who the actor is, what it may see and decide, what the key holds); `due_at` is the next instant at
  which they change by time alone.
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
    available: [],
    permissions: [],
    ready: false
  ]

  @type t :: %__MODULE__{}
end
