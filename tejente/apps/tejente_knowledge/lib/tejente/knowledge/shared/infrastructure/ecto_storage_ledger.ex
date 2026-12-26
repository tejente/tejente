defmodule Tejente.Knowledge.Shared.Infrastructure.EctoStorageLedger do
  @moduledoc """
  The bytes of the networks with a limit in Postgres (OR10, ADR-121). A reservation takes a lock of the network until
  its short transaction ends, with nothing external inside it. The limit comes from outside the context:

  `config :tejente_knowledge, #{inspect(__MODULE__)}, limit: {module, function}`, called with the network, answers
  the bytes or nil; with none configured no network has a limit.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.StorageLedger

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, Repo, Sql}

  # `$4`: how long parts live. Those of an upload that a file is made of are the bytes of that file.
  @used """
  SELECT COALESCE(SUM(l.bytes), 0)::bigint FROM knowledge.storage_ledger l
   WHERE l.network_id = $1 AND l.key IS DISTINCT FROM $2
     AND (NOT l.part OR (
           l.upload IS DISTINCT FROM $3
           AND l.at > clock_timestamp() - make_interval(secs => $4)
           AND NOT EXISTS (SELECT 1 FROM knowledge.storage_ledger f
                            WHERE f.network_id = $1 AND NOT f.part AND f.upload = l.upload)))
  """

  @impl true
  def limit(%Scope{network_id: network}) do
    case Application.get_env(:tejente_knowledge, __MODULE__, [])[:limit] do
      {module, function} -> apply(module, function, [network])
      nil -> nil
    end
  end

  @impl true
  def used(scope, except, part_seconds),
    do: sum(Sql.network(scope), except[:key], except[:upload], part_seconds)

  @impl true
  def reserve(scope, entry, limit, part_seconds) do
    network = Sql.network(scope)

    EctoUnitOfWork.in_areas(scope, [], fn _tx ->
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended('storage:' || $1, 0))::text", [
        network
      ])

      # a file takes the place of its parts; a part goes next to the others
      upload = if entry.part?, do: nil, else: entry.upload
      others = sum(network, entry.key, upload, part_seconds)

      if others + entry.bytes <= limit or entry.bytes <= bytes(network, entry.key),
        do: write(network, entry, part_seconds),
        else: :full
    end)
  end

  defp sum(network, key, upload, part_seconds) do
    [[bytes]] = Sql.rows(@used, [network, key, upload, part_seconds / 1])
    bytes
  end

  defp bytes(network, key) do
    case Sql.rows(
           "SELECT bytes FROM knowledge.storage_ledger WHERE network_id = $1 AND key = $2",
           [network, key]
         ) do
      [[bytes]] -> bytes
      [] -> -1
    end
  end

  defp write(network, entry, part_seconds) do
    Sql.run(
      "DELETE FROM knowledge.storage_ledger WHERE network_id = $1 AND part " <>
        "AND at <= clock_timestamp() - make_interval(secs => $2)",
      [network, part_seconds / 1]
    )

    """
    INSERT INTO knowledge.storage_ledger AS l (network_id, key, bytes, upload, part, kept, at)
    VALUES ($1, $2, $3, $4, $5, false, clock_timestamp())
    ON CONFLICT (network_id, key) DO UPDATE
       SET bytes = EXCLUDED.bytes, upload = EXCLUDED.upload, at = EXCLUDED.at
    """
    |> Sql.run([network, entry.key, entry.bytes, entry.upload, entry.part?])

    # an upload lives while any of its parts is written, as the vault sees it
    if entry.part?,
      do:
        Sql.run(
          "UPDATE knowledge.storage_ledger SET at = clock_timestamp() " <>
            "WHERE network_id = $1 AND part AND upload = $2",
          [network, entry.upload]
        )

    :ok
  end

  @impl true
  def keep(scope, %{bytes: nil, key: key}) do
    Sql.run(
      "UPDATE knowledge.storage_ledger SET kept = true WHERE network_id = $1 AND key = $2",
      [
        Sql.network(scope),
        key
      ]
    )

    :ok
  end

  # written again if another write of the same content failed meanwhile and took the entry
  def keep(scope, entry) do
    """
    INSERT INTO knowledge.storage_ledger (network_id, key, bytes, upload, part, kept, at)
    VALUES ($1, $2, $3, $4, false, true, clock_timestamp())
    ON CONFLICT (network_id, key) DO UPDATE SET kept = true
    """
    |> Sql.run([Sql.network(scope), entry.key, entry.bytes, entry.upload])

    :ok
  end

  @impl true
  def release(scope, key) do
    Sql.run(
      "DELETE FROM knowledge.storage_ledger WHERE network_id = $1 AND key = $2 AND NOT kept",
      [Sql.network(scope), key]
    )

    :ok
  end

  @impl true
  def pending(scope, seconds) do
    ("SELECT key FROM knowledge.storage_ledger WHERE network_id = $1 AND NOT part AND NOT kept " <>
       "AND at <= clock_timestamp() - make_interval(secs => $2)")
    |> Sql.rows([Sql.network(scope), seconds / 1])
    |> List.flatten()
  end

  @impl true
  def forget(reader, key) do
    Sql.run("DELETE FROM knowledge.storage_ledger WHERE network_id = $1 AND key = $2", [
      Sql.network(reader),
      key
    ])

    :ok
  end

  @impl true
  def forget_upload(reader, upload) do
    Sql.run(
      "DELETE FROM knowledge.storage_ledger WHERE network_id = $1 AND part AND upload = $2",
      [
        Sql.network(reader),
        upload
      ]
    )

    :ok
  end
end
