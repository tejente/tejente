defmodule Tejente.Knowledge.Secrets.Domain.SecretCipher do
  @moduledoc """
  The encryption at rest of a requested secret (OS25, ADR-104): a key of the network, and the network and the
  id of the request bound to what is sealed. `:no_key` when the installation has none: nothing is ever kept in
  the clear.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @callback available?(Scope.t()) :: boolean()

  @callback seal(Scope.t(), id :: String.t(), plaintext :: binary()) ::
              {:ok, %{ciphertext: binary(), iv: binary()}} | {:error, :no_key}

  @callback open(Scope.t(), id :: String.t(), ciphertext :: binary(), iv :: binary()) ::
              {:ok, binary()} | {:error, :no_key | :cannot_open}
end
