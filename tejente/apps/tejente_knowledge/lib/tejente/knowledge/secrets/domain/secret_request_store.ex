defmodule Tejente.Knowledge.Secrets.Domain.SecretRequestStore do
  @moduledoc """
  Requested secrets (ADR-104), of one network. Writes take a `Tx`; reading with one locks the rows. `paste/4`
  and `take/3` are single atomic statements: one decides whose text is stored, the other who reads it. Their
  PINs and audit are those of `SecretStore`.
  """
  alias Tejente.Knowledge.Secrets.Domain.SecretRequest
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type id :: String.t()
  @type sealed :: %{ciphertext: binary(), iv: binary()}

  @callback insert(Tx.t(), SecretRequest.t()) :: :ok
  @callback get(Tx.reader(), id()) :: SecretRequest.t() | nil

  @doc "The waiting, unexpired request of a paste token hash."
  @callback find(Tx.reader(), token_hash :: binary(), now :: DateTime.t()) ::
              SecretRequest.t() | nil

  @doc "Those of a requester (the member and the account behind it), newest first."
  @callback list(Tx.reader(), owner :: String.t(), owner_user_id :: String.t()) ::
              [SecretRequest.t()]

  @doc "The open ones whose date is reached."
  @callback due(Tx.reader(), now :: DateTime.t()) :: [SecretRequest.t()]

  @doc "Stores the sealed text of a waiting, unexpired request, for one caller only, and forgets the token."
  @callback paste(Tx.t(), id(), sealed(), now :: DateTime.t()) :: :ok | :gone

  @doc "Gives the sealed text of a pasted, unexpired request to one caller only, and deletes it."
  @callback take(Tx.t(), id(), now :: DateTime.t()) :: {:ok, sealed()} | :gone

  @doc "Destroys what an open request holds: `:cancelled` before its date, `:expired` from it on."
  @callback close(Tx.t(), id(), :cancelled | :expired, now :: DateTime.t()) :: :ok | :gone
end
