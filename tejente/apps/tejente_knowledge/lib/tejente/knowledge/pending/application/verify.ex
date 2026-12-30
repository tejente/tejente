defmodule Tejente.Knowledge.Pending.Application.Verify do
  @moduledoc """
  PN17: the periodic check (a process of the scheduler). Each tray not checked for a while is compared with
  what rebuilding it would give; a difference is repaired and told by telemetry
  (`[:knowledge, :pending, :drift]`). None is expected beyond a race of an instant.
  """
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Rebuild, Trays}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  # Each check is a rebuild: a few per tick, the longest unchecked first.
  @per_tick 50

  @spec run(Deps.t()) :: {:ok, %{checked: non_neg_integer(), repaired: non_neg_integer()}}
  def run(%Deps{trays: nil}), do: {:ok, %{checked: 0, repaired: 0}}

  def run(%Deps{} = d) do
    {d, trays} = Deps.deciding(d, &to_check/1)
    results = Enum.map(trays, &check(d, &1.key_id))

    {:ok,
     %{
       checked: Enum.count(results, &(&1 != :skipped)),
       repaired: Enum.count(results, &(&1 == :repaired))
     }}
  end

  defp to_check(d) do
    since = DateTime.add(Context.now(d), -d.config.pending_verify_after_s, :second)

    d.scope
    |> d.trays.list()
    |> Enum.filter(&(&1.ready and due?(&1.verified_at, since)))
    |> Enum.sort_by(&stamp(&1.verified_at))
    |> Enum.take(@per_tick)
  end

  defp due?(nil, _since), do: true
  defp due?(at, since), do: DateTime.compare(at, since) != :gt

  defp check(d, key_id) do
    d.trays.lock(d.scope, key_id, fn ->
      case d.trays.get(d.scope, key_id) do
        %{ready: true} = tray -> compare(d, tray)
        _ -> :skipped
      end
    end)
  end

  defp compare(d, tray) do
    case Trays.query_of(d, tray) do
      :gone ->
        Rebuild.build(d, tray, :gone)
        :skipped

      {keyed, q} ->
        stored = d.trays.items(d.scope, tray.key_id)
        fresh = Trays.compute(keyed, q, Trays.held(q))

        cond do
          # not applied yet: a difference is only the delay of the process
          d.trays.changes(d.scope, 1) != [] ->
            :skipped

          # changed for a reason no event tells: rebuilt, not a drift
          tray.fingerprint != Trays.fingerprint(keyed, q) or ApplyChanges.due?(tray, q.now) ->
            Rebuild.build(d, tray, :stale)
            :same

          same?(stored, fresh) ->
            :ok = d.trays.put(d.scope, %{tray | verified_at: q.now}, [], [])
            :same

          true ->
            repair(d, tray, stored, fresh)
        end
    end
  end

  defp repair(d, tray, stored, fresh) do
    {stored, fresh} = {MapSet.new(stored, &shape/1), MapSet.new(fresh, &shape/1)}

    :telemetry.execute(
      [:knowledge, :pending, :drift],
      %{
        missing: MapSet.size(MapSet.difference(fresh, stored)),
        extra: MapSet.size(MapSet.difference(stored, fresh))
      },
      %{network: d.scope.network_id, key_id: tray.key_id}
    )

    Rebuild.build(d, tray, :drift)
    :repaired
  end

  defp same?(a, b), do: MapSet.new(a, &shape/1) == MapSet.new(b, &shape/1)

  defp shape(i),
    do:
      {i.type, i.id, i.area, stamp(i.since), i.urgency, stamp(i.expires_at), Enum.sort(i.covers)}

  defp stamp(nil), do: nil
  defp stamp(at), do: DateTime.to_unix(at, :microsecond)
end
