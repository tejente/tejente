defmodule Tejente.Knowledge.Exports.Infrastructure.EctoExportStore do
  @moduledoc """
  The exports on Postgres. Each lease is taken and kept by one statement on the clock of the database, as the
  claims of uploads (ADR-105). What is told for the admin log goes to the outbox in the transaction of its
  change.
  """
  @behaviour Tejente.Knowledge.Exports.Domain.ExportStore

  alias Tejente.Knowledge.Exports.Domain.Export
  alias Tejente.Knowledge.Shared.Infrastructure.{Outbox, Repo, Sql}
  alias Tejente.KnowledgeContracts.NetworkExportActed

  @columns "id, state, requested_by, requested_at, holder, attempts, progress, refs, vault_ref, size, " <>
             "ready_at, expires_at, failure, failure_detail, protection"
  @free "(lease_until IS NULL OR lease_until <= clock_timestamp())"
  # NX21: the derived key of a password is kept only while the job that needs it is not over
  @drop_key "protection = protection - 'key'"

  @impl true
  def create(scope, %Export{} = export, event) do
    network = Sql.network(scope)

    transaction(fn ->
      inserted =
        Sql.run(
          "INSERT INTO knowledge.network_exports " <>
            "(network_id, id, state, requested_by, requested_at, progress, protection) " <>
            "VALUES ($1, $2, 'preparing', $3, $4, $5, $6) " <>
            "ON CONFLICT (network_id) WHERE state = 'preparing' DO NOTHING",
          [
            network,
            export.id,
            export.requested_by,
            export.requested_at,
            export.progress,
            export.protection
          ],
          log: false
        )

      if inserted == 1 do
        :ok = publish(network, event)
        {:ok, export}
      else
        preparing(scope, export, event)
      end
    end)
  end

  # the one in the way may have ended between the two statements: then this one goes in
  defp preparing(scope, export, event) do
    case Enum.find(list(scope), &(&1.state == :preparing)) do
      nil -> create(scope, export, event)
      current -> {:preparing, current}
    end
  end

  @impl true
  def list(scope),
    do: select("WHERE network_id = $1 ORDER BY requested_at DESC, id DESC", [Sql.network(scope)])

  @impl true
  def get(scope, id),
    do: "WHERE network_id = $1 AND id = $2" |> select([Sql.network(scope), id]) |> List.first()

  @impl true
  def claim(scope, id, holder, seconds) do
    ("UPDATE knowledge.network_exports SET holder = $3, " <>
       "lease_until = clock_timestamp() + make_interval(secs => $4), attempts = attempts + 1 " <>
       "WHERE network_id = $1 AND id = $2 AND state = 'preparing' AND #{@free} " <>
       "RETURNING #{@columns}")
    |> Sql.rows([Sql.network(scope), id, holder, seconds / 1])
    |> case do
      [row] -> {:ok, export(row)}
      [] -> :busy
    end
  end

  @impl true
  def renew(scope, id, holder, seconds, progress) do
    ("UPDATE knowledge.network_exports SET " <>
       "lease_until = clock_timestamp() + make_interval(secs => $4), progress = $5 " <>
       "WHERE network_id = $1 AND id = $2 AND holder = $3 AND state = 'preparing'")
    |> Sql.run([Sql.network(scope), id, holder, seconds / 1, progress]) == 1
  end

  @impl true
  def add_ref(scope, id, holder, ref) do
    ("UPDATE knowledge.network_exports SET refs = array_append(refs, $4) " <>
       "WHERE network_id = $1 AND id = $2 AND holder = $3 AND state = 'preparing'")
    |> Sql.run([Sql.network(scope), id, holder, ref]) == 1
  end

  @impl true
  def finish(scope, id, holder, done) do
    network = Sql.network(scope)

    transaction(fn ->
      updated =
        Sql.run(
          "UPDATE knowledge.network_exports SET state = 'ready', holder = NULL, lease_until = NULL, " <>
            "vault_ref = $4, size = $5, ready_at = $6, expires_at = $7, #{@drop_key} " <>
            "WHERE network_id = $1 AND id = $2 AND holder = $3 AND state = 'preparing'",
          [network, id, holder, done.ref, done.size, done.ready_at, done.expires_at]
        )

      if updated == 1, do: {:ok, replace(network, id, done.ready_at)}, else: :lost
    end)
  end

  defp replace(network, id, at) do
    old =
      Sql.rows(
        "SELECT id, state FROM knowledge.network_exports " <>
          "WHERE network_id = $1 AND id <> $2 AND state IN ('ready', 'failed') FOR UPDATE",
        [network, id]
      )

    for [old_id, state] <- old do
      Sql.run(
        "UPDATE knowledge.network_exports SET state = 'removed', #{@drop_key} " <>
          "WHERE network_id = $1 AND id = $2",
        [network, old_id]
      )

      if state == "ready",
        do: :ok = publish(network, %{export_id: old_id, action: :removed, by: "system", at: at})

      old_id
    end
  end

  @impl true
  def fail(scope, id, holder, failure, detail, expires_at) do
    ("UPDATE knowledge.network_exports SET state = 'failed', holder = NULL, lease_until = NULL, " <>
       "failure = $4, failure_detail = $5, expires_at = $6, #{@drop_key} " <>
       "WHERE network_id = $1 AND id = $2 AND holder = $3 AND state = 'preparing'")
    |> Sql.run([Sql.network(scope), id, holder, failure, detail, expires_at]) == 1
  end

  @impl true
  def release(scope, id, holder) do
    Sql.run(
      "UPDATE knowledge.network_exports SET holder = NULL, lease_until = NULL " <>
        "WHERE network_id = $1 AND id = $2 AND holder = $3",
      [Sql.network(scope), id, holder]
    )

    :ok
  end

  @impl true
  def remove(scope, id, event) do
    network = Sql.network(scope)

    transaction(fn ->
      removed =
        Sql.run(
          "UPDATE knowledge.network_exports SET state = 'removed', #{@drop_key} " <>
            "WHERE network_id = $1 AND id = $2 AND state <> 'removed'",
          [network, id]
        )

      if removed == 1 and event != nil, do: :ok = publish(network, event)
      removed == 1
    end)
  end

  @impl true
  def delete(scope, id) do
    ("DELETE FROM knowledge.network_exports " <>
       "WHERE network_id = $1 AND id = $2 AND state = 'removed' AND #{@free}")
    |> Sql.run([Sql.network(scope), id])
    |> case do
      1 -> :ok
      0 -> :leased
    end
  end

  @impl true
  def record(scope, event), do: transaction(fn -> publish(Sql.network(scope), event) end)

  @impl true
  def pending(now) do
    prepare =
      Sql.instance_rows(
        "SELECT network_id, id FROM knowledge.network_exports " <>
          "WHERE state = 'preparing' AND #{@free} ORDER BY requested_at, id",
        []
      )

    sweep =
      Sql.instance_rows(
        "SELECT DISTINCT network_id FROM knowledge.network_exports " <>
          "WHERE (state = 'removed' AND #{@free}) OR expires_at <= $1",
        [now]
      )

    %{prepare: Enum.map(prepare, &List.to_tuple/1), sweep: List.flatten(sweep)}
  end

  defp select(rest, params),
    do:
      "SELECT #{@columns} FROM knowledge.network_exports #{rest}"
      |> Sql.rows(params)
      |> Enum.map(&export/1)

  defp export([
         id,
         state,
         requested_by,
         requested_at,
         holder,
         attempts,
         progress,
         refs,
         ref,
         size,
         ready_at,
         expires_at,
         failure,
         detail,
         protection
       ]) do
    %Export{
      id: id,
      state: String.to_existing_atom(state),
      requested_by: requested_by,
      requested_at: requested_at,
      holder: holder,
      attempts: attempts,
      progress: progress,
      refs: refs,
      ref: ref,
      size: size,
      ready_at: ready_at,
      expires_at: expires_at,
      failure: failure,
      failure_detail: detail,
      protection: protection
    }
  end

  # the statements run as the app role and the outbox as the login one, in one transaction
  defp transaction(fun) do
    {:ok, result} = Repo.transaction(fun)
    result
  end

  defp publish(network, event) do
    Outbox.publish([
      %NetworkExportActed{
        network_id: network,
        export_id: event.export_id,
        action: Atom.to_string(event.action),
        by: event.by,
        at: DateTime.to_iso8601(event.at),
        entry_id: "export:" <> Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
      }
    ])
  end
end
