defmodule Tejente.Knowledge.Ingest.Domain.ImportJobStore do
  @moduledoc """
  Import jobs (ADR-015). Reads with a `Tx` lock the rows.
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @type job :: Tejente.Knowledge.Ingest.Domain.ImportJob.t()

  @doc "The job, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: job() | nil

  @doc "Pending and running jobs, oldest first."
  @callback runnable(Scope.t()) :: [job()]

  @doc "The most recent jobs of any status, newest first (the web lists the caller's)."
  @callback recent(Scope.t(), limit :: pos_integer()) :: [job()]

  @doc "Stores or replaces the job."
  @callback save(Tx.t(), job()) :: :ok
end
