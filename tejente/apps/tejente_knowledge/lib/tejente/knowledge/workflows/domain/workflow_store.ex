defmodule Tejente.Knowledge.Workflows.Domain.WorkflowStore do
  @moduledoc "Workflow templates and their versions (ADR-080). Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type workflow :: Tejente.Knowledge.Workflows.Domain.Workflow.t()
  @type version :: Tejente.Knowledge.Workflows.Domain.WorkflowVersion.t()
  @type filter :: %{optional(:areas) => [String.t()] | nil, optional(:states) => [atom()] | nil}

  @doc "The workflow, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: workflow() | nil

  @doc "Workflows of the given areas (`nil` = every area) and states (`nil` = every state), in creation order."
  @callback list(Tx.reader(), filter()) :: [workflow()]

  @doc "Stores or replaces the workflow. An area holds one proposed or active workflow at most."
  @callback save(Tx.t(), workflow()) :: :ok

  @doc "The version, or nil."
  @callback get_version(Tx.reader(), id :: String.t()) :: version() | nil

  @doc "Every version of the workflow, by number."
  @callback versions(Tx.reader(), workflow_id :: String.t()) :: [version()]

  @doc "Versions of the given areas (`nil` = every area) and states (`nil` = every state), in creation order."
  @callback list_versions(Tx.reader(), filter()) :: [version()]

  @doc "Stores or replaces the version. A workflow holds one pending version at most."
  @callback save_version(Tx.t(), version()) :: :ok
end
