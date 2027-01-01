defmodule Tejente.Knowledge.Test.InMemory.ExportStore do
  @moduledoc "Exports of a network in memory. `pending/1` crosses networks, which only the database does."
  @behaviour Tejente.Knowledge.Exports.Domain.ExportStore

  alias Tejente.Knowledge.Exports.Domain.Export
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @impl true
  def create(scope, export, event) do
    case Enum.find(list(scope), &(&1.state == :preparing)) do
      nil ->
        put(scope, export)
        record(scope, event)
        {:ok, export}

      current ->
        {:preparing, current}
    end
  end

  @impl true
  def list(scope),
    do:
      scope
      |> all()
      |> Enum.sort_by(&{DateTime.to_unix(&1.requested_at, :microsecond), &1.id}, :desc)

  @impl true
  def get(scope, id), do: Enum.find(all(scope), &(&1.id == id))

  @impl true
  def claim(scope, id, holder, seconds) do
    case get(scope, id) do
      %Export{state: :preparing} = export ->
        if free?(scope, id) do
          lease(scope, id, seconds)
          claimed = %{export | holder: holder, attempts: export.attempts + 1}
          put(scope, claimed)
          {:ok, claimed}
        else
          :busy
        end

      _ ->
        :busy
    end
  end

  @impl true
  def renew(scope, id, holder, seconds, progress) do
    held(scope, id, holder, fn export ->
      lease(scope, id, seconds)
      %{export | progress: progress}
    end)
  end

  @impl true
  def add_ref(scope, id, holder, ref),
    do: held(scope, id, holder, &%{&1 | refs: &1.refs ++ [ref]})

  @impl true
  def finish(scope, id, holder, done) do
    finished =
      held(scope, id, holder, fn export ->
        struct!(export, Map.merge(done, %{state: :ready, holder: nil}))
      end)

    if finished do
      lease(scope, id, 0)

      replaced =
        for old <- all(scope), old.id != id, old.state in [:ready, :failed] do
          put(scope, %{old | state: :removed})

          if old.state == :ready,
            do:
              record(scope, %{
                export_id: old.id,
                action: :removed,
                by: "system",
                at: done.ready_at
              })

          old.id
        end

      {:ok, replaced}
    else
      :lost
    end
  end

  @impl true
  def fail(scope, id, holder, failure, detail, expires_at) do
    held(scope, id, holder, fn export ->
      lease(scope, id, 0)

      %{
        export
        | state: :failed,
          holder: nil,
          failure: failure,
          failure_detail: detail,
          expires_at: expires_at
      }
    end)
  end

  @impl true
  def release(scope, id, holder) do
    case get(scope, id) do
      %Export{holder: ^holder} = export ->
        lease(scope, id, 0)
        put(scope, %{export | holder: nil})

      _ ->
        :ok
    end

    :ok
  end

  @impl true
  def remove(scope, id, event) do
    case get(scope, id) do
      %Export{state: state} = export when state != :removed ->
        put(scope, %{export | state: :removed})
        if event, do: record(scope, event)
        true

      _ ->
        false
    end
  end

  @impl true
  def delete(scope, id) do
    with %Export{state: :removed} <- get(scope, id),
         true <- free?(scope, id) do
      Env.update_db(scope, fn db ->
        kept = db.network_exports |> OMap.values() |> Enum.reject(&(&1.id == id))
        %{db | network_exports: Enum.reduce(kept, OMap.new(), &OMap.put(&2, &1.id, &1))}
      end)

      :ok
    else
      _ -> :leased
    end
  end

  @impl true
  def record(scope, event) do
    Env.update_db(scope, &%{&1 | export_events: &1.export_events ++ [event]})
    :ok
  end

  @impl true
  def pending(_now), do: %{prepare: [], sweep: []}

  defp all(scope), do: OMap.values(Env.db(scope).network_exports)

  defp put(scope, export) do
    Env.update_db(
      scope,
      &%{&1 | network_exports: OMap.put(&1.network_exports, export.id, export)}
    )
  end

  # what the holder writes, while it still holds it
  defp held(scope, id, holder, fun) do
    case get(scope, id) do
      %Export{state: :preparing, holder: ^holder} = export ->
        put(scope, fun.(export))
        true

      _ ->
        false
    end
  end

  # the database clock, which no test moves
  defp lease(scope, id, seconds) do
    until = System.monotonic_time(:millisecond) + seconds * 1000
    Env.update_db(scope, &%{&1 | export_leases: Map.put(&1.export_leases, id, until)})
  end

  defp free?(scope, id),
    do:
      Env.db(scope).export_leases[id] == nil or
        Env.db(scope).export_leases[id] <= System.monotonic_time(:millisecond)
end
