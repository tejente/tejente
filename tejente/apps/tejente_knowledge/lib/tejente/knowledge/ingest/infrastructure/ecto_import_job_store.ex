defmodule Tejente.Knowledge.Ingest.Infrastructure.EctoImportJobStore do
  @moduledoc "Import jobs: runnable ones are the pending and the running."
  @behaviour Tejente.Knowledge.Ingest.Domain.ImportJobStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.import_jobs WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [job] -> job
      [] -> nil
    end
  end

  @impl true
  def runnable(scope) do
    Sql.objects(
      """
      SELECT data FROM knowledge.import_jobs
      WHERE network_id = $1 AND status IN ('pending', 'running') ORDER BY seq
      """,
      [Sql.network(scope)]
    )
  end

  @impl true
  def recent(scope, limit) do
    Sql.objects(
      "SELECT data FROM knowledge.import_jobs WHERE network_id = $1 ORDER BY seq DESC LIMIT $2",
      [Sql.network(scope), limit]
    )
  end

  @impl true
  def save(tx, job) do
    Sql.run(
      """
      INSERT INTO knowledge.import_jobs (network_id, id, status, data) VALUES ($1, $2, $3, $4)
      ON CONFLICT (network_id, id) DO UPDATE SET status = $3, data = $4
      """,
      [Sql.network(tx), job.id, Atom.to_string(job.status), Codec.encode(job)]
    )

    :ok
  end
end
