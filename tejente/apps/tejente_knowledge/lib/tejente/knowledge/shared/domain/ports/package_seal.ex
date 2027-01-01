defmodule Tejente.Knowledge.Shared.Domain.Ports.PackageSeal do
  @moduledoc """
  Sealing the package of a network with a password (ADR-160). The password goes in and does not come out: what is
  kept is a `lock`, the key derived from it sealed with the key of the instance and bound to one use
  (`context`), so that a job can go on with it later. No key leaves the adapter in the clear.
  """

  @typedoc ~s(`%{"kdf", "iterations", "salt", "key"}`, all that a job keeps; without `"key"` it opens nothing.)
  @type lock :: %{optional(String.t()) => term()}

  @type header_error :: :unsupported | :cost | :damaged

  @doc "The bytes a protected file starts with, which say how it was sealed."
  @callback header_bytes() :: pos_integer()

  @doc "Whether a file that starts with `head` is a protected one."
  @callback protected?(head :: binary()) :: boolean()

  @doc "What the first bytes of a file say: `:plain`, or how it was sealed, or why it cannot be taken."
  @callback header(head :: binary()) :: :plain | {:ok, map()} | {:error, header_error()}

  @doc "A lock for a new file with `password`."
  @callback lock(password :: term(), context :: String.t()) ::
              {:ok, lock()} | {:error, {:password, :too_short | :too_long | :invalid}}

  @doc "The lock that opens the file that starts with `head`, if `password` is its one."
  @callback unlock(head :: binary(), password :: term(), context :: String.t()) ::
              {:ok, lock()} | {:error, :wrong_password | :not_protected | header_error()}

  @doc "Writes at `target` the file of `source`, sealed. Each writing has a key of its own."
  @callback protect(lock(), context :: String.t(), source :: Path.t(), target :: Path.t()) ::
              :ok | {:error, :no_key | {:unwritable, term()}}

  @doc "Writes at `target` what the pieces of a protected file hold; nothing is left there unless all of it."
  @callback unprotect(lock(), context :: String.t(), pieces :: Enumerable.t(), target :: Path.t()) ::
              :ok | {:error, :no_key | :damaged | header_error() | {:unwritable, term()}}
end
