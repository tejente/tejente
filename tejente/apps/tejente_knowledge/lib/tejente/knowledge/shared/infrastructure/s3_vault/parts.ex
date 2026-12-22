defmodule Tejente.Knowledge.Shared.Infrastructure.S3Vault.Parts do
  @moduledoc """
  Where the parts of uploads are when the vault is on S3 (AD9, ADR-105), two tenant tables under row level
  security. This, and not a listing of the bucket, is the truth about them:

  - `vault_uploads`: one row per upload with something kept or being received, and when it was last written,
    on the clock of the database. It is what the sweep looks at, and its row is the lock that keeps the sweep
    and a writer apart.
  - `vault_parts`: one row per part, naming the object that holds the version that counts and the salt its
    key is derived with. Each write of a part is an object of its own, so a reader never meets a mix of two.

  Objects that stop being named are queued in `vault_deletions` (`Records`), in the same statement.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoUnitOfWork, Sql}

  # how long a replaced version stays, so whoever is reading it can finish
  @replaced_seconds 3600

  @type part :: %{object_key: String.t(), salt: binary(), size: non_neg_integer()}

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
    EctoUnitOfWork.in_areas(scope, [], fn _tx ->
      # first the row of the upload: the sweep skips it while it is locked
      :ok = touch(scope, upload)

      ("DELETE FROM knowledge.vault_deletions " <>
         "WHERE network_id = $1 AND object_key = $2 AND state = 'upload'")
      |> Sql.run([network, part.object_key])
      |> case do
        1 -> replace(network, upload, number, part)
        0 -> {:error, :upload_expired}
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

  # What follows removes uploads with their parts and queues the objects, in one statement each, so it is
  # undone with the caller's transaction. `gone` names the uploads.
  defp remove(gone) do
    """
    WITH gone AS (#{gone}),
    parts AS (
      DELETE FROM knowledge.vault_parts p USING gone
       WHERE p.network_id = $1 AND p.upload = gone.upload
      RETURNING p.object_key
    ),
    queued AS (
      INSERT INTO knowledge.vault_deletions (network_id, object_key, state, not_before)
      SELECT $1, object_key, 'delete', $2 FROM parts
    )
    DELETE FROM knowledge.vault_uploads u USING gone
     WHERE u.network_id = $1 AND u.upload = gone.upload
    RETURNING u.upload
    """
  end

  @spec drop(Scope.t(), String.t()) :: :ok
  def drop(%Scope{network_id: network}, upload) do
    "SELECT upload FROM knowledge.vault_uploads WHERE network_id = $1 AND upload = $3 FOR UPDATE"
    |> remove()
    |> Sql.rows([network, DateTime.utc_now(), upload])

    :ok
  end

  @spec drop_document(Scope.t(), String.t()) :: :ok
  def drop_document(%Scope{network_id: network}, document_id) do
    ("SELECT upload FROM knowledge.vault_uploads " <>
       "WHERE network_id = $1 AND document_id = $3 FOR UPDATE")
    |> remove()
    |> Sql.rows([network, DateTime.utc_now(), document_id])

    :ok
  end

  @doc """
  Removes at most `limit` uploads not written for `seconds` (on the clock of the database) that nobody is
  completing, and answers their ids. What is being written or claimed is left.
  """
  @spec sweep(Scope.t(), number(), pos_integer()) :: [String.t()]
  def sweep(%Scope{network_id: network}, seconds, limit) do
    """
    SELECT u.upload FROM knowledge.vault_uploads u
     WHERE u.network_id = $1 AND u.touched_at < clock_timestamp() - make_interval(secs => $3)
       AND NOT EXISTS (SELECT 1 FROM knowledge.upload_claims c
                        WHERE c.network_id = $1 AND c.upload = u.upload AND c.expires_at > clock_timestamp())
     ORDER BY u.touched_at LIMIT $4 FOR UPDATE SKIP LOCKED
    """
    |> remove()
    |> Sql.rows([network, DateTime.utc_now(), seconds / 1, limit])
    |> Enum.map(&hd/1)
    |> Enum.sort()
  end
end
