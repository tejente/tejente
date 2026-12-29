defmodule Tejente.Knowledge.Test.InMemory.TrayStore do
  @moduledoc """
  The trays of `pending` in a test world. Its queue of changes is the events of the network past the last one
  applied, as the trigger of the database would leave them.
  """
  @behaviour Tejente.Knowledge.Pending.Domain.TrayStore

  alias Tejente.Knowledge.Pending.Domain.Tray
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env, Locks}

  # A change with no event of its own is placed after the events there were when it was noted, as the
  # `seq` of the table would place it. Its `seq` is negative so it never meets the position of an event.
  @impl true
  def note(tx, type) do
    seq = -System.unique_integer([:positive, :monotonic])
    at = Clock.now(tx)

    Env.update_net(tx, fn net ->
      change = %{seq: seq, type: type, at: at, after: length(net.db.events)}
      %{net | notes: net.notes ++ [change]}
    end)
  end

  @impl true
  def get(scope, key_id), do: Env.net(scope).trays[key_id]

  @impl true
  def list(scope), do: Env.net(scope).trays |> Map.values() |> Enum.sort_by(& &1.key_id)

  # Asking again keeps the dates of the tray that was there, as the upsert of the table does.
  @impl true
  def request(scope, tray) do
    Env.update_net(scope, fn net ->
      kept = Map.take(net.trays[tray.key_id] || %{}, [:due_at, :verified_at])
      put_in(net.trays[tray.key_id], Map.merge(%{tray | ready: false}, kept))
    end)
  end

  @impl true
  def mark_stale(scope, key_id) do
    Env.update_net(scope, fn net ->
      if Map.has_key?(net.trays, key_id),
        do: update_in(net.trays[key_id], &%{&1 | ready: false, next_by_source: nil}),
        else: net
    end)
  end

  @impl true
  def items(scope, key_id), do: Map.get(Env.net(scope).tray_items, key_id, [])

  # `[]` keeps every item and adds none; an item of a type and id already there is left as it was
  # (`ON CONFLICT DO NOTHING` in the table).
  @impl true
  def put(scope, tray, items, types) do
    Env.update_net(scope, fn net ->
      current = Map.get(net.tray_items, tray.key_id, [])

      kept =
        case types do
          :all -> []
          types -> Enum.reject(current, &(&1.type in types))
        end

      items = if types == [], do: [], else: items

      %{
        net
        | trays: Map.put(net.trays, tray.key_id, tray),
          tray_items:
            Map.put(net.tray_items, tray.key_id, Enum.uniq_by(kept ++ items, &{&1.type, &1.id}))
      }
    end)
  end

  @impl true
  def delete(scope, key_id) do
    Env.update_net(
      scope,
      &%{&1 | trays: Map.delete(&1.trays, key_id), tray_items: Map.delete(&1.tray_items, key_id)}
    )
  end

  # One writer at a time per tray of a network; the same process may ask again for the lock it holds
  # (the advisory lock of the table is reentrant too).
  @impl true
  def lock(scope, key_id, fun) do
    key = {:tray, scope.network_id, key_id}

    if Process.get(key) do
      fun.()
    else
      locks = Env.get(scope.handle, & &1.locks)
      Locks.acquire(locks, key)
      Process.put(key, true)

      try do
        fun.()
      after
        Process.delete(key)
        Locks.release(locks, key)
      end
    end
  end

  @impl true
  def changes(scope, limit) do
    net = Env.net(scope)

    events =
      net.db.events
      |> Enum.with_index(1)
      |> Enum.reject(fn {_event, seq} -> seq <= net.applied or seq in net.dropped end)
      |> Enum.map(fn {event, seq} ->
        {{seq, 0}, %{seq: seq, type: event.type, at: event.at}}
      end)

    notes = Enum.map(net.notes, &{{&1.after, 1}, Map.delete(&1, :after)})

    (events ++ notes) |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)) |> Enum.take(limit)
  end

  # Exactly the changes given are removed. `applied` is the run of events dropped from the first one on.
  @impl true
  def drop_changes(_scope, []), do: :ok

  def drop_changes(scope, seqs) do
    {noted, events} = Enum.split_with(seqs, &(&1 < 0))

    Env.update_net(scope, fn net ->
      {applied, dropped} = advance(net.applied, MapSet.union(net.dropped, MapSet.new(events)))

      %{
        net
        | applied: applied,
          dropped: dropped,
          notes: Enum.reject(net.notes, &(&1.seq in noted))
      }
    end)
  end

  defp advance(applied, dropped) do
    if MapSet.member?(dropped, applied + 1),
      do: advance(applied + 1, MapSet.delete(dropped, applied + 1)),
      else: {applied, dropped}
  end

  @impl true
  def waiting?(scope, now) do
    changes(scope, 1) != [] or
      Enum.any?(list(scope), &(not &1.ready or Tray.came_due?(&1, now)))
  end

  @impl true
  def lag(scope) do
    case changes(scope, 1) do
      [%{at: at}] -> max(DateTime.diff(Clock.now(scope), at), 0)
      [] -> 0
    end
  end

  @impl true
  def stats(scope) do
    net = Env.net(scope)

    %{
      trays: map_size(net.trays),
      waiting: Enum.count(net.trays, fn {_, t} -> not t.ready end),
      items: net.tray_items |> Map.values() |> Enum.map(&length/1) |> Enum.sum()
    }
  end
end
