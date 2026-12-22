defmodule Tejente.Knowledge.Shared.Domain.Ports.UploadClaims do
  @moduledoc """
  Who is completing an upload (CU31, ADR-105): one at a time across every server of the same database. A claim
  ends by itself after `seconds`, so a server that dies blocks nothing for longer. `holder` is a random
  token of one completion: who no longer holds the claim cannot renew nor release it, which fences off a
  completion that was taken over. The time is that of the store, never of a server.
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @doc "Takes the claim unless another holds one that has not ended: whether it was taken."
  @callback acquire(Scope.t(), upload :: String.t(), holder :: String.t(), seconds :: number()) ::
              boolean()

  @doc """
  Makes the claim last `seconds` from now: false when `holder` no longer holds it. Given a transaction,
  nobody else can take the claim until it ends.
  """
  @callback renew(Tx.reader(), upload :: String.t(), holder :: String.t(), seconds :: number()) ::
              boolean()

  @doc "Gives the claim up, if `holder` still holds it."
  @callback release(Scope.t(), upload :: String.t(), holder :: String.t()) :: :ok
end
