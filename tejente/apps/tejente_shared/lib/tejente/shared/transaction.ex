defmodule Tejente.Shared.Transaction do
  @moduledoc """
  Unit of work port. `run/1` executes `fun` atomically; when `fun` returns
  `{:error, reason}` every change (aggregate and events) is rolled back.
  """
  @callback run((-> :ok | {:ok, term()} | {:error, term()})) ::
              :ok | {:ok, term()} | {:error, term()}
end
