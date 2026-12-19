defmodule Tejente.Knowledge.Test.InMemory.TrayStore do
  @moduledoc """
  The trays of `pending` in a test world. Its queue of changes is the events of the network past the last one
  applied, as the trigger of the database would leave them.
  """
  @behaviour Tejente.Knowledge.Pending.Domain.TrayStore

  alias Tejente.Knowledge.Test.InMemory.{Clock, Env}

  @impl true
  def note(tx, type) do
    seq = -System.unique_integer([:positive])
    change = %{seq: seq, type: type, at: Clock.now(tx)}
    Env.update_net(tx, &%{&1 | notes: &1.notes ++ [change]})
  end

  @impl true
  def get(scope, key_id), do: Env.net(scope).trays[key_id]

  @impl true
  def list(scope), do: Env.net(scope).trays |> Map.values() |> Enum.sort_by(& &1.key_id)

  @impl true
  def request(scope, tray),
    do: Env.update_net(scope, &put_in(&1.trays[tray.key_id], %{tray | ready: false}))

  @impl true
  def mark_stale(scope, key_id),
    do: Env.update_net(scope, &put_in(&1.trays[key_id].ready, false))

  @impl true
  def items(scope, key_id), do: Map.get(Env.net(scope).tray_items, key_id, [])

  @impl true
  def put(scope, tray, items, types) do
    Env.update_net(scope, fn net ->
      kept =
        case types do
          :all -> []
          types -> net.tray_items |> Map.get(tray.key_id, []) |> Enum.reject(&(&1.type in types))
        end

      %{
        net
        | trays: Map.put(net.trays, tray.key_id, tray),
          tray_items: Map.put(net.tray_items, tray.key_id, kept ++ items)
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

  @impl true
  def lock(_scope, _key_id, fun), do: fun.()

  @impl true
  def changes(scope, limit) do
    net = Env.net(scope)

    events =
      net.db.events
      |> Enum.with_index(1)
      |> Enum.drop(net.applied)
      |> Enum.map(fn {event, seq} -> %{seq: seq, type: event.type, at: event.at} end)

    Enum.take(events ++ net.notes, limit)
  end

  @impl true
  def drop_changes(_scope, []), do: :ok

  def drop_changes(scope, seqs) do
    {noted, events} = Enum.split_with(seqs, &(&1 < 0))

    Env.update_net(scope, fn net ->
      %{
        net
        | applied: Enum.max(events, fn -> net.applied end),
          notes: Enum.reject(net.notes, &(&1.seq in noted))
      }
    end)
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
