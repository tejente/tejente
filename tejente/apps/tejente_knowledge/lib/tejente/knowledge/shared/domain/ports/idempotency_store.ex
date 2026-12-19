defmodule Tejente.Knowledge.Shared.Domain.Ports.IdempotencyStore do
  @moduledoc """
  Result of every write request by `requestId` (ADR-005/020). Inside a transaction a second save fails with
  `:duplicate_request` (and rolls back); outside, the first result stays.
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @doc "The stored result, or nil."
  @callback get(Scope.t(), key :: String.t()) :: term() | nil

  @doc "Stores the result, atomically with the effects when given a `Tx`."
  @callback save(Tx.reader(), key :: String.t(), result :: term()) ::
              :ok | {:error, :duplicate_request}
end
