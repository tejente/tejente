defmodule Tejente.Knowledge.Shared.Infrastructure.EctoUploadClaims do
  @moduledoc """
  The claims of completions in Postgres (CU31, ADR-105): one row per upload, taken and renewed by a single
  statement each, on the clock of the database, so the clocks of the servers do not count. No transaction is
  held while a file is being completed. A claim left by a server that died is taken over once it ends, and is
  deleted after a day by the next completion of the network.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.UploadClaims

  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  @impl true
  def acquire(scope, upload, holder, seconds) do
    network = Sql.network(scope)

    Sql.run(
      "DELETE FROM knowledge.upload_claims " <>
        "WHERE network_id = $1 AND expires_at < clock_timestamp() - interval '1 day'",
      [network]
    )

    """
    INSERT INTO knowledge.upload_claims AS c (network_id, upload, holder, expires_at)
    VALUES ($1, $2, $3, clock_timestamp() + make_interval(secs => $4))
    ON CONFLICT (network_id, upload) DO UPDATE
       SET holder = EXCLUDED.holder, expires_at = EXCLUDED.expires_at
     WHERE c.expires_at <= clock_timestamp()
    """
    |> Sql.run([network, upload, holder, seconds / 1]) == 1
  end

  @impl true
  def renew(reader, upload, holder, seconds) do
    ("UPDATE knowledge.upload_claims " <>
       "SET expires_at = clock_timestamp() + make_interval(secs => $4) " <>
       "WHERE network_id = $1 AND upload = $2 AND holder = $3")
    |> Sql.run([Sql.network(reader), upload, holder, seconds / 1]) == 1
  end

  @impl true
  def release(scope, upload, holder) do
    Sql.run(
      "DELETE FROM knowledge.upload_claims WHERE network_id = $1 AND upload = $2 AND holder = $3",
      [Sql.network(scope), upload, holder]
    )

    :ok
  end
end
