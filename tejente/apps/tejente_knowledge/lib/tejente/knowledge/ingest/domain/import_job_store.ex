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

  @doc "Every job of any status, newest first (`list_imports` shows the caller's)."
  @callback all(Scope.t()) :: [job()]

  @doc "Stores or replaces the job."
  @callback save(Tx.t(), job()) :: :ok
end
