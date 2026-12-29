defmodule Tejente.Knowledge.Pending.Application.Rebuild do
  @moduledoc """
  PN16: a tray computed again from the tables, for a key or for every tray of the network. Idempotent: run
  twice it leaves the same. Used for a new key, for a tray that is missing or out of date, and by the
  operator.
  """
  alias Tejente.Knowledge.Pending.Application.{Sources, Trays}
  alias Tejente.Knowledge.Shared.Application.Deps

  @doc "Rebuilds the tray of `key_id`; `:gone` when there is none, or its actor left (it is removed)."
  def key(%Deps{} = d, key_id, reason \\ :requested) do
    d.trays.lock(d.scope, key_id, fn ->
      case d.trays.get(d.scope, key_id) do
        nil -> :gone
        tray -> build(d, tray, reason)
      end
    end)
  end

  @doc "Rebuilds every tray of the network."
  def network(%Deps{} = d) do
    built = for tray <- d.trays.list(d.scope), key(d, tray.key_id, :operator) == :built, do: tray
    {:ok, %{trays: length(built)}}
  end

  @doc false
  # Inside the lock of the tray.
  def build(%Deps{} = d, tray, reason) do
    case Trays.query_of(d, tray) do
      :gone ->
        :ok = d.trays.delete(d.scope, tray.key_id)
        :gone

      {d, q} ->
        sources = Trays.held(q, Sources.all())
        items = Trays.compute(d, q, sources)
        next = Trays.next_changes(d, q, sources)

        :ok =
          d.trays.put(
            d.scope,
            %{
              tray
              | ready: true,
                fingerprint: Trays.fingerprint(d, q),
                next_by_source: next,
                due_at: Trays.earliest(next),
                verified_at: q.now
            },
            items,
            :all
          )

        :telemetry.execute([:knowledge, :pending, :rebuild], %{items: length(items)}, %{
          network: d.scope.network_id,
          reason: reason
        })

        :built
    end
  end
end
