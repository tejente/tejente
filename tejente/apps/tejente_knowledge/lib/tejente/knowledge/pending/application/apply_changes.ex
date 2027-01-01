defmodule Tejente.Knowledge.Pending.Application.ApplyChanges do
  @moduledoc """
  PN13: brings the trays of a network up to date with what changed, and builds those that were asked for.

  Each change is one domain event of the network. A tray computes again the sources that declare one of the
  types that changed, and of those the next instant at which the clock changes their items (PF23), so applying a change twice leaves the same (at-least-once: a change is dropped only
  after every tray was written). A tray that fails is left to be rebuilt, is told in `failed` and does not
  stop the others.
  """
  alias Tejente.Knowledge.Pending.Application.{Rebuild, Sources, Trays}
  alias Tejente.Knowledge.Pending.Domain.Tray
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.Scope

  @batch 500

  @type result :: %{
          changes: non_neg_integer(),
          written: non_neg_integer(),
          failed: [{String.t(), String.t()}]
        }

  @doc """
  PF12: a poll of the network. It asks the trays first and only with something to do loads the deps (`load`),
  and with them the configuration, and runs; else `:idle`. A network still being imported (NI2) is not open:
  nothing of it can be loaded yet, and what waits stays waiting.
  """
  @spec poll(Scope.t(), module(), module(), DateTime.t(), (-> Deps.t())) ::
          {:ok, result()} | :idle
  def poll(%Scope{} = scope, trays, status, now, load) do
    if trays.waiting?(scope, now) and status.status(scope) != :importing,
      do: run(load.()),
      else: :idle
  end

  @spec run(Deps.t()) :: {:ok, result()}
  def run(%Deps{} = d), do: {:ok, apply_batch(d, %{changes: 0, written: 0, failed: []})}

  defp apply_batch(d, acc) do
    lag = d.trays.lag(d.scope)
    changes = d.trays.changes(d.scope, @batch)
    types = changes |> Enum.map(& &1.type) |> MapSet.new()
    now = Context.now(d)

    results =
      d.scope
      |> d.trays.list()
      |> Enum.filter(&(changes != [] or not &1.ready or Tray.came_due?(&1, now)))
      |> Enum.map(&update(d, &1, types))

    :ok = d.trays.drop_changes(d.scope, Enum.map(changes, & &1.seq))

    acc = %{
      changes: acc.changes + length(changes),
      written: acc.written + Enum.count(results, &(&1 == :written)),
      failed: acc.failed ++ for({:failed, key, why} <- results, do: {key, why})
    }

    if length(changes) == @batch do
      apply_batch(d, acc)
    else
      if acc.changes > 0,
        do:
          :telemetry.execute(
            [:knowledge, :pending, :apply],
            %{changes: acc.changes, written: acc.written, lag_ms: lag * 1000},
            %{network: d.scope.network_id}
          )

      acc
    end
  end

  defp update(d, %{key_id: key}, types) do
    d.trays.lock(d.scope, key, fn ->
      case d.trays.get(d.scope, key) do
        nil -> :kept
        tray -> refresh(d, tray, types)
      end
    end)
  rescue
    error ->
      # not `request`: waking the process again would repeat a failure that persists, with no pause. The
      # next poll or change of the network tries again.
      :ok = d.trays.mark_stale(d.scope, key)
      {:failed, key, Exception.format(:error, error, __STACKTRACE__)}
  end

  defp refresh(d, %{ready: false} = tray, _types), do: written(Rebuild.build(d, tray, :requested))

  defp refresh(d, tray, types) do
    case Trays.query_of(d, tray) do
      :gone -> written(Rebuild.build(d, tray, :gone))
      {keyed, q} -> refresh(d, keyed, q, tray, types)
    end
  end

  defp refresh(d, keyed, q, tray, types) do
    cond do
      tray.fingerprint != Trays.fingerprint(keyed, q) or due?(tray, q.now) ->
        written(Rebuild.build(d, tray, :stale))

      (affected = affected(q, types)) != [] ->
        :ok = replace(keyed, q, tray, affected)
        :written

      true ->
        :kept
    end
  end

  defp affected(q, types),
    do:
      q
      |> Trays.held(Sources.all())
      |> Enum.filter(fn source -> Enum.any?(source.events(), &MapSet.member?(types, &1)) end)

  defp replace(d, q, tray, affected) do
    next = next_changes(d, q, tray, affected)

    d.trays.put(
      d.scope,
      %{tray | next_by_source: next, due_at: Trays.earliest(next)},
      Trays.compute(d, q, affected),
      Enum.map(affected, & &1.type())
    )
  end

  # The instants kept, with those of the sources touched asked again. A tray that lacks one (written by the
  # release before, PF26) asks every source once.
  defp next_changes(d, q, tray, affected) do
    timed = q |> Trays.held(Sources.all()) |> Enum.filter(&Trays.timed?/1)
    kept = Map.take(tray.next_by_source || %{}, Enum.map(timed, & &1.type()))
    asked = if map_size(kept) == length(timed), do: affected, else: timed

    Map.merge(kept, Trays.next_changes(d, q, asked))
  end

  defp written(:built), do: :written
  defp written(:gone), do: :kept

  @doc false
  def due?(%{due_at: nil}, _now), do: false
  def due?(%{due_at: at}, now), do: DateTime.compare(at, now) != :gt
end
