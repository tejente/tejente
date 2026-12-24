defmodule Tejente.Knowledge.Shared.Infrastructure.S3Vault.Parts do
  @moduledoc """
  Where the parts of uploads are when the vault is on S3 (AD9, ADR-105), two tenant tables under row level
  security. This, and not a listing of the bucket, is the truth about them:

  - `vault_uploads`: one row per upload with something kept or being received, and when it was last written,
    on the clock of the database. It is what the sweep looks at, and its row is the lock that keeps the sweep
    and a writer apart.
  - `vault_parts`: one row per part, naming the object that holds the version that counts and the salt its
    key is derived with. Each write of a part is an object of its own, so a reader never meets a mix of two.

  Objects that stop being named are queued in `vault_deletions` (`Records`), in the same transaction.

  ## Lock order (AD9)

  Whoever touches more than one of these tables and `vault_files` (`Records`) takes, in one transaction and
  in this order:

  1. the lock of the network (`lock_network!/2`): shared by whoever writes a part (`announce`, `goes_on`,
     `commit`) or records a file (`Records.commit`), exclusive for what must see them all (deleting the
     network, the removal of orphan parts);
  2. the rows of `vault_uploads`;
  3. **in a later statement**, the rows of `vault_parts`: a statement keeps the picture it started with, so
     one that had waited for a writer would not see the part that writer added;
  4. the rows of `vault_files`;
  5. rows of `vault_deletions`.

  - A writer of a part takes 1, 2, 3.
  - `drop`, `drop_document` and `sweep` take 2, 3 (the sweep skips what is locked, so it never waits).
  - A retirement (`CustodyEnd`) is `drop_document` and then `Records.shred`, in one unit of work: 2, 3, 4.
  - `Records.forget_network` takes 1 (exclusive), 2, 3, 4; the generic purge of the network runs after it in
    the same transaction.
  - A completion records the file (`Records.commit`) and drops the parts (`drop`) in transactions apart,
    and a deposit records it in one of its own.
  - `Records.take_due` only reads these tables and skips locked rows of the queue.

  Whoever records an object removes its announcement, a row of the queue that nobody else holds under the
  lock of the network, before it touches the rest.
  """
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Scope}
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, Repo, Sql}
  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.Records

  # how long a replaced version stays, so whoever is reading it can finish
  @replaced_seconds 3600

  @type part :: %{object_key: String.t(), salt: binary(), size: non_neg_integer()}

  @doc """
  Runs `fun` in one transaction of the network: the caller's unit of work when it is in one, or else one of
  its own, whatever the status of the network: only for what removes parts, the purge of the vault included.
  """
  @spec atomically(Scope.t(), (-> result)) :: result when result: term()
  def atomically(%Scope{network_id: network} = scope, fun) do
    if Sql.in_unit_of_work?(network),
      do: fun.(),
      else: EctoUnitOfWork.whatever_status(scope, fn _tx -> fun.() end)
  end

  @doc "Takes the lock of the network until the transaction ends (see the lock order above)."
  @spec lock_network!(String.t(), :shared | :exclusive) :: :ok
  def lock_network!(network, mode) do
    function =
      if mode == :shared, do: "pg_advisory_xact_lock_shared", else: "pg_advisory_xact_lock"

    Repo.query!("SELECT #{function}(hashtextextended('vault_parts:' || $1, 0))::text", [network])
    :ok
  end

  # What writes a part: refused as an upload that is over when the network is deleted (TN13).
  defp writing(%Scope{network_id: network} = scope, fun) do
    EctoUnitOfWork.in_areas(scope, [], fn _tx ->
      :ok = lock_network!(network, :shared)
      fun.()
    end)
  rescue
    error in DomainError ->
      if error.code == :not_found,
        do: {:error, :upload_expired},
        else: reraise(error, __STACKTRACE__)
  catch
    # thrown so that the touch is undone too: nothing of a refused part stays
    :upload_expired -> {:error, :upload_expired}
  end

  @doc """
  Says that a part is going to be sent to `object_key`: the upload is being written. Refused when the network
  is deleted.
  """
  @spec announce(Scope.t(), String.t(), String.t(), DateTime.t()) ::
          :ok | {:error, :upload_expired}
  def announce(scope, upload, object_key, until) do
    writing(scope, fn ->
      :ok = touch(scope, upload)
      Records.start_upload(scope, object_key, until)
    end)
  end

  @doc """
  Says that the part is still arriving. False, and nothing changes, when its announcement is no longer
  good: the job took it, or the network was deleted.
  """
  @spec goes_on(Scope.t(), String.t(), String.t(), DateTime.t()) :: boolean()
  def goes_on(scope, upload, object_key, until) do
    writing(scope, fn ->
      :ok = touch(scope, upload)
      Records.upload_goes_on(scope, object_key, nil, until) || throw(:upload_expired)
    end) == true
  end

  @doc "Says that the upload is being written."
  @spec touch(Scope.t(), String.t()) :: :ok
  def touch(%Scope{network_id: network}, upload) do
    Sql.run(
      """
      INSERT INTO knowledge.vault_uploads (network_id, upload, touched_at)
      VALUES ($1, $2, clock_timestamp())
      ON CONFLICT (network_id, upload) DO UPDATE SET touched_at = clock_timestamp()
      """,
      [network, upload]
    )

    :ok
  end

  @spec bind(Scope.t(), String.t(), String.t()) :: :ok
  def bind(%Scope{network_id: network}, upload, document_id) do
    Sql.run(
      "UPDATE knowledge.vault_uploads SET document_id = $3 WHERE network_id = $1 AND upload = $2",
      [network, upload, document_id]
    )

    :ok
  end

  @spec find(Scope.t(), String.t(), pos_integer()) :: part() | nil
  def find(%Scope{network_id: network}, upload, number) do
    ("SELECT object_key, salt, size FROM knowledge.vault_parts " <>
       "WHERE network_id = $1 AND upload = $2 AND number = $3")
    |> Sql.rows([network, upload, number])
    |> case do
      [[object_key, salt, size]] -> %{object_key: object_key, salt: salt, size: size}
      [] -> nil
    end
  end

  @spec sizes(Scope.t(), String.t()) :: %{pos_integer() => non_neg_integer()}
  def sizes(%Scope{network_id: network}, upload) do
    "SELECT number, size FROM knowledge.vault_parts WHERE network_id = $1 AND upload = $2"
    |> Sql.rows([network, upload])
    |> Map.new(fn [number, size] -> {number, size} end)
  end

  @doc """
  Records a part whose object has been sent, in place of the version before. `{:error, :upload_expired}`
  when the job took the object meanwhile (or the network was purged): nothing is recorded.
  """
  @spec commit(Scope.t(), String.t(), pos_integer(), part()) :: :ok | {:error, :upload_expired}
  def commit(%Scope{network_id: network} = scope, upload, number, part) do
    writing(scope, fn ->
      # first the row of the upload: the sweep skips it while it is locked
      :ok = touch(scope, upload)

      ("DELETE FROM knowledge.vault_deletions " <>
         "WHERE network_id = $1 AND object_key = $2 AND state = 'upload'")
      |> Sql.run([network, part.object_key])
      |> case do
        1 -> replace(network, upload, number, part)
        0 -> throw(:upload_expired)
      end
    end)
  end

  defp replace(network, upload, number, part) do
    Sql.run(
      """
      INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before)
      SELECT $1, object_key, 'delete', $4 FROM knowledge.vault_parts
       WHERE network_id = $1 AND upload = $2 AND number = $3
      """,
      [network, upload, number, DateTime.add(DateTime.utc_now(), @replaced_seconds)]
    )

    Sql.run(
      """
      INSERT INTO knowledge.vault_parts (network_id, upload, number, object_key, salt, size)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, upload, number) DO UPDATE
         SET object_key = EXCLUDED.object_key, salt = EXCLUDED.salt, size = EXCLUDED.size
      """,
      [network, upload, number, part.object_key, part.salt, part.size]
    )

    :ok
  end

  # Removes the parts of uploads whose rows the caller holds locked, queues their objects and removes the
  # uploads: statements of their own, after the lock, so they see what a writer they waited for added.
  defp remove(_network, []), do: :ok

  defp remove(network, uploads) do
    Sql.run(
      """
      WITH parts AS (
        DELETE FROM knowledge.vault_parts WHERE network_id = $1 AND upload = ANY($3)
        RETURNING object_key
      )
      INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before)
      SELECT $1, object_key, 'delete', $2 FROM parts
      """,
      [network, DateTime.utc_now(), uploads]
    )

    Sql.run("DELETE FROM knowledge.vault_uploads WHERE network_id = $1 AND upload = ANY($2)", [
      network,
      uploads
    ])

    :ok
  end

  @spec drop(Scope.t(), String.t()) :: :ok
  def drop(%Scope{network_id: network} = scope, upload) do
    atomically(scope, fn ->
      "SELECT upload FROM knowledge.vault_uploads WHERE network_id = $1 AND upload = $2 FOR UPDATE"
      |> Sql.rows([network, upload])
      |> Enum.map(&hd/1)
      |> then(&remove(network, &1))
    end)
  end

  @spec drop_document(Scope.t(), String.t()) :: :ok
  def drop_document(%Scope{network_id: network} = scope, document_id) do
    atomically(scope, fn ->
      ("SELECT upload FROM knowledge.vault_uploads " <>
         "WHERE network_id = $1 AND document_id = $2 ORDER BY upload FOR UPDATE")
      |> Sql.rows([network, document_id])
      |> Enum.map(&hd/1)
      |> then(&remove(network, &1))
    end)
  end

  @doc """
  Queues the objects of at most `limit` parts that have no upload, and removes their rows. Nothing should
  leave one; this is what removes it if something did. No writer runs meanwhile.
  """
  @spec remove_orphans(Scope.t(), pos_integer()) :: non_neg_integer()
  def remove_orphans(%Scope{network_id: network} = scope, limit) do
    atomically(scope, fn ->
      :ok = lock_network!(network, :exclusive)

      Sql.run(
        """
        WITH orphans AS (
          SELECT p.upload, p.number FROM knowledge.vault_parts p
           WHERE p.network_id = $1 AND NOT EXISTS (SELECT 1 FROM knowledge.vault_uploads u
                                                    WHERE u.network_id = $1 AND u.upload = p.upload)
           LIMIT $3 FOR UPDATE SKIP LOCKED
        ),
        gone AS (
          DELETE FROM knowledge.vault_parts p USING orphans o
           WHERE p.network_id = $1 AND p.upload = o.upload AND p.number = o.number
          RETURNING p.object_key
        )
        INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before)
        SELECT $1, object_key, 'delete', $2 FROM gone
        """,
        [network, DateTime.utc_now(), limit]
      )
    end)
  end

  @doc "The networks, at most `limit`, with a part that has no upload."
  @spec networks_with_orphans(pos_integer()) :: [String.t()]
  def networks_with_orphans(limit) do
    """
    SELECT DISTINCT p.network_id FROM knowledge.vault_parts p
     WHERE NOT EXISTS (SELECT 1 FROM knowledge.vault_uploads u
                        WHERE u.network_id = p.network_id AND u.upload = p.upload)
     LIMIT $1
    """
    |> Sql.instance_rows([limit])
    |> Enum.map(&hd/1)
  end

  @doc """
  Removes at most `limit` uploads not written for `seconds` (on the clock of the database) that nobody is
  completing, and answers their ids. What is being written or claimed is left.
  """
  @spec sweep(Scope.t(), number(), pos_integer()) :: [String.t()]
  def sweep(%Scope{network_id: network} = scope, seconds, limit) do
    atomically(scope, fn ->
      uploads =
        """
        SELECT u.upload FROM knowledge.vault_uploads u
         WHERE u.network_id = $1 AND u.touched_at < clock_timestamp() - make_interval(secs => $2)
           AND NOT EXISTS (SELECT 1 FROM knowledge.upload_claims c
                            WHERE c.network_id = $1 AND c.upload = u.upload
                              AND c.expires_at > clock_timestamp())
         ORDER BY u.touched_at LIMIT $3 FOR UPDATE SKIP LOCKED
        """
        |> Sql.rows([network, seconds / 1, limit])
        |> Enum.map(&hd/1)

      :ok = remove(network, uploads)
      Enum.sort(uploads)
    end)
  end
end
