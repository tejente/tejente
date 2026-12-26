defmodule Tejente.Knowledge.Shared.Infrastructure.S3Vault.Records do
  @moduledoc """
  The records of the S3 vault in Postgres (AD7, AD8, AD11), three tenant tables under row level security:

  - `vault_files`: one row per file of a network, with its wrapped key and where its object is. Deleting the
    row is the shred: the object can no longer be opened. `origin` is `disk` while the file is one the copy of
    a disk vault brought (AD10) and nothing has stored it since: only such a file is removed because the disk
    shredded it (AD12).
  - `vault_shredded`: the refs shredded here, so that the copy does not bring them back (AD11). Storing the
    same content again removes the mark.
  - `vault_deletions`: objects with no record. `upload`: one being sent, removed if it is not recorded
    before `not_before`. `delete`: to be removed from `not_before` on.

  Every write of an object is announced here **before** it starts, so whatever dies in the middle leaves a row
  that says what to remove, and it is recorded only if that row is still an `upload`: an object the job has
  taken is never recorded. Statements join the unit of work of the caller when there is one.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, Sql}
  alias Tejente.Knowledge.Shared.Infrastructure.S3Vault.Parts

  # how long the job keeps what it took before another run tries it again
  @lease_seconds 300
  @batch 100

  @type file_record :: %{
          object_key: String.t(),
          format: String.t() | nil,
          wrapped_key: binary(),
          size: non_neg_integer(),
          name: String.t() | nil,
          media_type: String.t() | nil,
          area: String.t() | nil,
          visibility: String.t() | nil,
          retain_until: DateTime.t() | nil
        }

  @spec find(Scope.t(), String.t()) :: file_record() | nil
  def find(%Scope{network_id: network}, ref) do
    """
    SELECT object_key, format, wrapped_key, size, name, media_type, area, visibility, retain_until
      FROM knowledge.vault_files WHERE network_id = $1 AND ref = $2
    """
    |> Sql.rows([network, ref])
    |> case do
      [[key, format, wrapped, size, name, media_type, area, visibility, retain_until]] ->
        %{
          object_key: key,
          format: format,
          wrapped_key: wrapped,
          size: size,
          name: name,
          media_type: media_type,
          area: area,
          visibility: visibility,
          retain_until: retain_until
        }

      [] ->
        nil
    end
  end

  @doc """
  Takes the meta of a file that is kept, never shortening its retention: false when it is not kept. The file
  is from then on one stored in S3, not one of the disk (AD12), and no longer marked as shredded (AD11).
  """
  @spec touch(Scope.t(), String.t(), map()) :: boolean()
  def touch(%Scope{network_id: network}, ref, meta) do
    """
    WITH kept AS (
      UPDATE knowledge.vault_files
         SET name = $3, media_type = $4, area = $5, visibility = $6,
             retain_until = GREATEST(retain_until, $7), origin = NULL
       WHERE network_id = $1 AND ref = $2
      RETURNING ref
    ),
    unmarked AS (
      DELETE FROM knowledge.vault_shredded
       WHERE network_id = $1 AND ref IN (SELECT ref FROM kept)
    )
    SELECT count(*) FROM kept
    """
    |> Sql.rows([network, ref | columns(meta)]) == [[1]]
  end

  @doc "Announces the upload of an object, which is removed unless it is recorded before `until`."
  @spec start_upload(Scope.t(), String.t(), DateTime.t()) :: :ok
  def start_upload(%Scope{network_id: network}, object_key, until) do
    1 =
      Sql.run(
        "INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before) " <>
          "VALUES ($1, $2, 'upload', $3)",
        [network, object_key, until]
      )

    :ok
  end

  @doc "Says that an upload goes on (and its multipart id): false when the job has taken it."
  @spec upload_goes_on(Scope.t(), String.t(), String.t() | nil, DateTime.t()) :: boolean()
  def upload_goes_on(%Scope{network_id: network}, object_key, upload_id, until) do
    ("UPDATE knowledge.vault_deletions SET upload_id = $3, not_before = $4 " <>
       "WHERE network_id = $1 AND object_key = $2 AND state = 'upload'")
    |> Sql.run([network, object_key, upload_id, until]) == 1
  end

  @doc """
  Records the file whose object has been sent. When another writer recorded the same content first, that
  record stays and takes the meta, and this object is queued for removal. `{:error, :upload_expired}` when the
  job took the upload meanwhile: nothing is recorded and the object is queued again.
  """
  @spec commit(Scope.t(), String.t(), map(), map()) :: :ok | {:error, :upload_expired}
  def commit(%Scope{network_id: network} = scope, ref, file, meta) do
    result =
      EctoUnitOfWork.in_areas(scope, [], fn _tx ->
        # not while the network is being deleted (the lock order of `Parts`)
        :ok = Parts.lock_network!(network, :shared)

        ("DELETE FROM knowledge.vault_deletions " <>
           "WHERE network_id = $1 AND object_key = $2 AND state = 'upload'")
        |> Sql.run([network, file.object_key])
        |> case do
          1 -> insert(network, ref, file, meta)
          0 -> {:error, :upload_expired}
        end
      end)

    with {:error, _} <- result do
      _ = abandon(scope, file.object_key, nil)
      result
    end
  end

  defp insert(network, ref, file, meta) do
    [name, media_type, area, visibility, retain_until] = columns(meta)

    [[kept]] =
      Sql.rows(
        """
        INSERT INTO knowledge.vault_files AS f
          (network_id, ref, object_key, format, wrapped_key, size, name, media_type, area, visibility,
           retain_until)
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
        ON CONFLICT (network_id, ref) DO UPDATE
           SET name = EXCLUDED.name, media_type = EXCLUDED.media_type, area = EXCLUDED.area,
               visibility = EXCLUDED.visibility,
               retain_until = GREATEST(f.retain_until, EXCLUDED.retain_until), origin = NULL
        RETURNING object_key
        """,
        [
          network,
          ref,
          file.object_key,
          file.format,
          file.wrapped_key,
          file.size,
          name,
          media_type,
          area,
          visibility,
          retain_until
        ]
      )

    if kept != file.object_key, do: queue(network, file.object_key, nil)

    unmark_row(network, ref)
  end

  @doc """
  Records a file the copy of a disk vault has sent and verified (AD10), in the unit of work of the caller:
  `:exists` when the content is already recorded, which is left as it is and the object queued for removal.
  """
  @spec commit_copy(Scope.t(), String.t(), map(), map()) ::
          :ok | :exists | {:error, :upload_expired}
  def commit_copy(%Scope{network_id: network}, ref, file, meta) do
    :ok = Parts.lock_network!(network, :shared)

    ("DELETE FROM knowledge.vault_deletions " <>
       "WHERE network_id = $1 AND object_key = $2 AND state = 'upload'")
    |> Sql.run([network, file.object_key])
    |> case do
      1 -> insert_copy(network, ref, file, meta)
      0 -> {:error, :upload_expired}
    end
  end

  defp insert_copy(network, ref, file, meta) do
    [name, media_type, area, visibility, retain_until] = columns(meta)

    inserted =
      Sql.run(
        """
        INSERT INTO knowledge.vault_files
          (network_id, ref, object_key, format, wrapped_key, size, name, media_type, area, visibility,
           retain_until, origin)
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, 'disk')
        ON CONFLICT (network_id, ref) DO NOTHING
        """,
        [
          network,
          ref,
          file.object_key,
          file.format,
          file.wrapped_key,
          file.size,
          name,
          media_type,
          area,
          visibility,
          retain_until
        ]
      )

    :ok = unmark_row(network, ref)

    if inserted == 1 do
      :ok
    else
      _ = queue(network, file.object_key, nil)
      :exists
    end
  end

  @doc """
  What a later copy takes from the disk record of a file already here: the longer retention, and the rest of
  the meta only while the file is still the disk's.
  """
  @spec refresh(Scope.t(), String.t(), map()) :: :ok
  def refresh(%Scope{network_id: network}, ref, meta) do
    Sql.run(
      """
      UPDATE knowledge.vault_files
         SET name = CASE WHEN origin = 'disk' THEN $3 ELSE name END,
             media_type = CASE WHEN origin = 'disk' THEN $4 ELSE media_type END,
             area = CASE WHEN origin = 'disk' THEN $5 ELSE area END,
             visibility = CASE WHEN origin = 'disk' THEN $6 ELSE visibility END,
             retain_until = GREATEST(retain_until, $7)
       WHERE network_id = $1 AND ref = $2
      """,
      [network, ref | columns(meta)]
    )

    :ok
  end

  @doc "The refs of the files of a network that are still the disk's (AD12)."
  @spec from_disk(Scope.t()) :: [String.t()]
  def from_disk(%Scope{network_id: network}) do
    ("SELECT ref FROM knowledge.vault_files " <>
       "WHERE network_id = $1 AND origin = 'disk' ORDER BY ref")
    |> Sql.rows([network])
    |> Enum.map(&hd/1)
  end

  @doc "These files are no longer the disk's: nothing that happens to the disk removes them."
  @spec disown(Scope.t(), [String.t()]) :: :ok
  def disown(%Scope{network_id: network}, refs) do
    Sql.run(
      "UPDATE knowledge.vault_files SET origin = NULL WHERE network_id = $1 AND ref = ANY($2)",
      [network, refs]
    )

    :ok
  end

  @doc "Whether the ref is marked as shredded (AD11)."
  @spec marked?(Scope.t(), String.t()) :: boolean()
  def marked?(%Scope{network_id: network}, ref) do
    "SELECT 1 FROM knowledge.vault_shredded WHERE network_id = $1 AND ref = $2"
    |> Sql.rows([network, ref]) != []
  end

  defp unmark_row(network, ref) do
    Sql.run("DELETE FROM knowledge.vault_shredded WHERE network_id = $1 AND ref = $2", [
      network,
      ref
    ])

    :ok
  end

  defp columns(meta),
    do: [meta[:name], meta[:media_type], meta[:area], meta[:visibility], meta[:retain_until]]

  @doc """
  Queues an object that will not be recorded. Answers the multipart upload it was being sent with, if any.
  """
  @spec abandon(Scope.t(), String.t(), String.t() | nil) :: String.t() | nil
  def abandon(%Scope{network_id: network}, object_key, upload_id),
    do: queue(network, object_key, upload_id)

  defp queue(network, object_key, upload_id) do
    [[upload]] =
      Sql.rows(
        """
        INSERT INTO knowledge.vault_deletions AS d (network_id, object_key, state, upload_id, not_before)
        VALUES ($1, $2, 'delete', $3, $4)
        ON CONFLICT (network_id, object_key) DO UPDATE
           SET state = 'delete', not_before = EXCLUDED.not_before,
               upload_id = COALESCE(EXCLUDED.upload_id, d.upload_id)
        RETURNING upload_id
        """,
        [network, object_key, upload_id, DateTime.utc_now()]
      )

    upload
  end

  @doc """
  Removes a record, queues its object and marks the ref as shredded (AD11), in one statement: it is undone with
  the caller's transaction. The mark is left even when there is no record (a file not copied from disk yet).
  """
  @spec shred(Scope.t(), String.t()) :: :ok
  def shred(%Scope{network_id: network}, ref) do
    Sql.run(
      """
      WITH gone AS (
        DELETE FROM knowledge.vault_files WHERE network_id = $1 AND ref = $2 RETURNING object_key
      ),
      mark AS (
        INSERT INTO knowledge.vault_shredded (network_id, ref, shredded_at) VALUES ($1, $2, $3)
        ON CONFLICT (network_id, ref) DO UPDATE SET shredded_at = EXCLUDED.shredded_at
      )
      INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before)
      SELECT $1, object_key, 'delete', $3 FROM gone
      """,
      [network, ref, DateTime.utc_now()]
    )

    :ok
  end

  @doc "`shred/2` of a file that is still the disk's (AD12): false, and nothing changes, when it is not."
  @spec shred_from_disk(Scope.t(), String.t()) :: boolean()
  def shred_from_disk(%Scope{network_id: network}, ref) do
    """
    WITH gone AS (
      DELETE FROM knowledge.vault_files
       WHERE network_id = $1 AND ref = $2 AND origin = 'disk'
      RETURNING ref, object_key
    ),
    mark AS (
      INSERT INTO knowledge.vault_shredded (network_id, ref, shredded_at)
      SELECT $1, ref, $3 FROM gone
      ON CONFLICT (network_id, ref) DO UPDATE SET shredded_at = EXCLUDED.shredded_at
    ),
    queued AS (
      INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before)
      SELECT $1, object_key, 'delete', $3 FROM gone
    )
    SELECT count(*) FROM gone
    """
    |> Sql.rows([network, ref, DateTime.utc_now()]) == [[1]]
  end

  @doc """
  Removes every record of a network and queues their objects. An upload under way can no longer be recorded;
  its object is removed once its time is past. In one transaction (the caller's, when it is in one), with
  the locks in the order `Parts` gives.
  """
  @spec forget_network(String.t()) :: :ok
  def forget_network(network) do
    Parts.atomically(Scope.new(network), fn ->
      # no writer of a part from here to the end of the transaction
      :ok = Parts.lock_network!(network, :exclusive)

      # first the uploads, which waits for whoever holds one; then, in a later statement, their parts
      Sql.run("DELETE FROM knowledge.vault_uploads WHERE network_id = $1", [network])

      Sql.run(
        """
        WITH gone AS (
          DELETE FROM knowledge.vault_parts WHERE network_id = $1 RETURNING object_key
        )
        INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before)
        SELECT $1, object_key, 'delete', $2 FROM gone
        """,
        [network, DateTime.utc_now()]
      )

      # the files after the parts, the order of a retirement
      Sql.run(
        """
        WITH gone AS (
          DELETE FROM knowledge.vault_files WHERE network_id = $1 RETURNING object_key
        )
        INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before)
        SELECT $1, object_key, 'delete', $2 FROM gone
        """,
        [network, DateTime.utc_now()]
      )

      Sql.run(
        "UPDATE knowledge.vault_deletions SET state = 'delete' WHERE network_id = $1",
        [network]
      )

      :ok
    end)
  end

  @spec expired(Scope.t(), DateTime.t()) :: [String.t()]
  def expired(%Scope{network_id: network}, now) do
    "SELECT ref FROM knowledge.vault_files WHERE network_id = $1 AND retain_until <= $2 ORDER BY ref"
    |> Sql.rows([network, now])
    |> Enum.map(&hd/1)
  end

  @doc "The networks, deleted ones too, with an object to remove at `now`."
  @spec networks_due(DateTime.t()) :: [String.t()]
  def networks_due(now) do
    "SELECT DISTINCT network_id FROM knowledge.vault_deletions WHERE not_before <= $1"
    |> Sql.instance_rows([now])
    |> Enum.map(&hd/1)
  end

  @doc """
  Takes some of what is due at `now`, so that no other run nor the writer of an upload has it: each object
  with its unfinished multipart upload. An object a record points at is never taken.
  """
  @spec take_due(Scope.t(), DateTime.t()) :: [{String.t(), String.t() | nil}]
  def take_due(%Scope{network_id: network}, now) do
    """
    UPDATE knowledge.vault_deletions d SET state = 'delete', not_before = $3
     WHERE d.network_id = $1 AND d.object_key IN (
       SELECT p.object_key FROM knowledge.vault_deletions p
        WHERE p.network_id = $1 AND p.not_before <= $2
          AND NOT EXISTS (SELECT 1 FROM knowledge.vault_files f
                           WHERE f.network_id = p.network_id AND f.object_key = p.object_key)
          AND NOT EXISTS (SELECT 1 FROM knowledge.vault_parts v
                           WHERE v.network_id = p.network_id AND v.object_key = p.object_key)
        ORDER BY p.not_before LIMIT #{@batch} FOR UPDATE SKIP LOCKED)
    RETURNING d.object_key, d.upload_id
    """
    |> Sql.rows([network, now, DateTime.add(now, @lease_seconds)])
    |> Enum.map(fn [object_key, upload_id] -> {object_key, upload_id} end)
  end

  @doc "The object is gone."
  @spec removed(Scope.t(), String.t()) :: :ok
  def removed(%Scope{network_id: network}, object_key) do
    Sql.run("DELETE FROM knowledge.vault_deletions WHERE network_id = $1 AND object_key = $2", [
      network,
      object_key
    ])

    :ok
  end
end
