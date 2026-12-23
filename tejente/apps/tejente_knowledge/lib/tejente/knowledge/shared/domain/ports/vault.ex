defmodule Tejente.Knowledge.Shared.Domain.Ports.Vault do
  @moduledoc """
  Immutable, content-addressed, encrypted file store with the network's prefix
  and key (ADR-026/031).
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type meta :: %{
          name: String.t(),
          media_type: String.t(),
          area: String.t(),
          visibility: String.t(),
          retain_until: DateTime.t() | nil
        }

  @doc "Stores content; the same content is stored once. A failure to store is `{:error, reason}`, nothing half kept."
  @callback put(Scope.t(), content :: binary(), meta()) ::
              {:ok, %{ref: String.t(), fingerprint: String.t()}} | {:error, term()}

  @doc "The content and its meta, or nil."
  @callback get(Scope.t(), ref :: String.t()) :: %{content: binary(), meta: map()} | nil

  @doc """
  Stores a file that arrives as a stream, sealed in blocks, without holding it whole (CU20, ADR-092).
  `fingerprint` is the sha256 the bytes must have (`"sha256:<hex>"`): they are hashed as they go and, if they
  are not that, nothing is stored (`{:error, :hash_mismatch}`). A disk without room answers `{:error, :no_space}`
  and leaves nothing. What `source` raises while it is read (a part that cannot be read back) is not
  answered here: it reaches the caller.
  """
  @callback put_stream(Scope.t(), Enumerable.t(), meta(), fingerprint :: String.t()) ::
              {:ok, %{ref: String.t(), fingerprint: String.t()}}
              | {:error, :hash_mismatch | :no_space | term()}

  @doc """
  The file as a stream of its content, its size and its meta, or nil. A file that cannot be read (altered,
  truncated, another key, gone, the storage not giving it) raises `VaultReadError`, when it is opened or while
  it is read; so does `get/2`.
  """
  @callback open(Scope.t(), ref :: String.t()) ::
              %{stream: Enumerable.t(), size: non_neg_integer(), meta: map()} | nil

  @doc "Whether the file is stored."
  @callback exists?(Scope.t(), ref :: String.t()) :: boolean()

  @doc "Starts keeping a part (a number from 1) of the upload `upload`; the same part again replaces it."
  @callback stage_open(Scope.t(), upload :: String.t(), number :: pos_integer()) ::
              {:ok, term()} | {:error, :no_space | term()}

  @doc "Adds bytes to a part being kept."
  @callback stage_write(handle :: term(), binary()) ::
              {:ok, term()} | {:error, :no_space | term()}

  @doc "Ends a part: its size and sha256 (hex). It replaces the part of that number."
  @callback stage_close(handle :: term()) ::
              {:ok, %{size: non_neg_integer(), sha256: String.t()}} | {:error, term()}

  @doc "Gives up a part being kept and removes what it wrote."
  @callback stage_abort(handle :: term()) :: :ok

  @doc "The parts kept for an upload: number to size."
  @callback stage_parts(Scope.t(), upload :: String.t()) :: %{pos_integer() => non_neg_integer()}

  @doc "The content of a kept part, as a stream that raises `VaultReadError` when it cannot be read."
  @callback stage_stream(Scope.t(), upload :: String.t(), number :: pos_integer()) ::
              Enumerable.t()

  @doc "Removes the parts of an upload. Idempotent."
  @callback stage_drop(Scope.t(), upload :: String.t()) :: :ok

  @doc "Removes the uploads whose last write is before `older_than`; the ids removed."
  @callback stage_sweep(Scope.t(), older_than :: DateTime.t()) :: [String.t()]

  @doc "Says that an upload is for a new version of a document, or became one."
  @callback stage_bind(Scope.t(), upload :: String.t(), document_id :: String.t()) :: :ok

  @doc """
  Removes the parts of the uploads bound to a retired document, where that is only database work and so is
  undone with the caller's transaction (the disk vault does nothing: its parts are swept).
  """
  @callback stage_drop_document(Scope.t(), document_id :: String.t()) :: :ok

  @doc "Destroys the file key: the content becomes unreadable."
  @callback shred(Scope.t(), ref :: String.t()) :: :ok

  @doc "Refs whose retention ended at `now` (legal hold excluded)."
  @callback list_expired(Scope.t(), now :: DateTime.t()) :: [String.t()]

  @doc "Removes every file of the scope's network and its key (a deleted network). Idempotent."
  @callback purge(Scope.t()) :: :ok

  @doc """
  Removes now what a purge of this scope left to be removed later (a vault whose files are remote). A vault
  that removes at once does not have it.
  """
  @callback flush(Scope.t()) :: :ok

  @optional_callbacks flush: 1
end
