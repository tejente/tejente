defmodule Tejente.Knowledge.Pending.Domain.TrayStore do
  @moduledoc """
  Where the trays of a network are kept (PN12), and the queue of what changed since they were last brought
  up to date: one entry per domain event, written in the transaction of the event.

  A change that no domain event tells is left in the same queue with `note/2`, in the transaction that makes
  it (PN20).

  Items are stored without text: type, object id, area, dates, urgency and what they cover.

  `next_by_source` is kept only as `put/4` wrote it: any other write of the tray (`request/2`, `mark_stale/2`
  or one of a release that does not know it) forgets it (PF26).
  """
  alias Tejente.Knowledge.Pending.Domain.{Item, Tray}
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @type change :: %{seq: pos_integer(), type: String.t()}

  @doc "Leaves a change with no domain event of its own in the queue, in the transaction `tx`."
  @callback note(Tx.t(), type :: String.t()) :: :ok

  @callback get(Scope.t(), key_id :: String.t()) :: Tray.t() | nil
  @callback list(Scope.t()) :: [Tray.t()]

  @doc "Leaves the tray of this profile to be built, and tells the process of the network."
  @callback request(Scope.t(), Tray.t()) :: :ok

  @doc "Leaves a tray to be built again, telling nobody: the next run of its network does it."
  @callback mark_stale(Scope.t(), key_id :: String.t()) :: :ok

  @callback items(Scope.t(), key_id :: String.t()) :: [Item.t()]

  @doc "Saves the tray and replaces its items of `types` (`:all`, or a list; `[]` keeps every item)."
  @callback put(Scope.t(), Tray.t(), [Item.t()], :all | [atom()]) :: :ok

  @callback delete(Scope.t(), key_id :: String.t()) :: :ok

  @doc "Runs `fun` while nobody else writes the tray of `key_id`."
  @callback lock(Scope.t(), key_id :: String.t(), (-> result)) :: result when result: term()

  @doc "The oldest changes not yet applied, at most `limit`."
  @callback changes(Scope.t(), limit :: pos_integer()) :: [change()]

  @callback drop_changes(Scope.t(), [pos_integer()]) :: :ok

  @doc """
  Whether the process of the network has something to do (PF12): a change waiting, a tray not ready, or one
  whose instant has come (`Tray.came_due?/2`). One read, with no configuration.
  """
  @callback waiting?(Scope.t(), now :: DateTime.t()) :: boolean()

  @doc "Seconds the oldest change not yet applied has been waiting; 0 with none."
  @callback lag(Scope.t()) :: non_neg_integer()

  @doc "Sizes of the network's trays, for the operator."
  @callback stats(Scope.t()) :: %{
              trays: non_neg_integer(),
              waiting: non_neg_integer(),
              items: non_neg_integer()
            }
end
