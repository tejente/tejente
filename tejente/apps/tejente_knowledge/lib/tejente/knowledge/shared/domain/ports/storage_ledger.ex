defmodule Tejente.Knowledge.Shared.Domain.Ports.StorageLedger do
  @moduledoc """
  What the files of a network with a limit take (OR10, ADR-121): one entry per content of the vault and per part of
  an upload, in the bytes that were sent, so the sum is the same whatever keeps them. An entry is written before
  the bytes are, so two files at once see each other. Networks with no limit have no entries.

  `entry`: `key` (the ref of a file, or a part of an upload), `bytes`, `upload` (whose part it is, or the upload a
  file is made of) and `part?`. While a file is made of an upload, its parts do not count: they are the same bytes.
  A part counts while its upload is alive: `part_seconds` since the last one was written.
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @type entry :: %{
          key: String.t(),
          bytes: non_neg_integer(),
          upload: String.t() | nil,
          part?: boolean()
        }

  @doc "The most bytes the network may keep, or nil when it has no limit."
  @callback limit(Scope.t()) :: pos_integer() | nil

  @doc "The bytes the network keeps, but for what `except` names: a `key` and the parts of an `upload`."
  @callback used(Scope.t(), except :: map(), part_seconds :: pos_integer()) :: non_neg_integer()

  @doc """
  Writes the entry when it fits in `limit`, one at a time in each network. `:full` writes nothing. What adds no bytes
  always fits. A file is pending until `keep/2`.
  """
  @callback reserve(Scope.t(), entry(), limit :: pos_integer(), part_seconds :: pos_integer()) ::
              :ok | :full

  @doc "The file of the entry is stored: it stays until `forget/2`."
  @callback keep(Scope.t(), entry()) :: :ok

  @doc "The write failed: the entry goes, unless it was kept before."
  @callback release(Scope.t(), key :: String.t()) :: :ok

  @doc "The refs of the files pending for longer than `seconds`: whoever wrote them died half way."
  @callback pending(Scope.t(), seconds :: pos_integer()) :: [String.t()]

  @doc "The file is gone. Inside a transaction, with it."
  @callback forget(Tx.reader(), key :: String.t()) :: :ok

  @doc "The parts of the upload are gone."
  @callback forget_upload(Tx.reader(), upload :: String.t()) :: :ok
end
