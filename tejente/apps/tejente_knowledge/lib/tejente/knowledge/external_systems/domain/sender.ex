defmodule Tejente.Knowledge.ExternalSystems.Domain.Sender do
  @moduledoc """
  The port that sends a signed message to a system. It answers the status of the answer and nothing else of it:
  the body is neither kept nor shown, and redirects are not followed. It is never called inside a transaction.
  """
  alias Tejente.Knowledge.ExternalSystems.Domain.Message

  @type reason ::
          :insecure
          | :refused_address
          | :unresolved
          | :certificate
          | :timeout
          | :unreachable
          | :failed

  @doc "Whether this installation sends to an address of this scheme at all."
  @callback accepts?(scope :: term(), url :: String.t()) :: boolean()

  @callback deliver(scope :: term(), Message.t()) :: {:ok, 100..599} | {:error, reason()}
end
