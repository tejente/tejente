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

  @doc "Stores content; the same content is stored once."
  @callback put(Scope.t(), content :: binary(), meta()) ::
              {:ok, %{ref: String.t(), fingerprint: String.t()}} | {:error, term()}

  @doc "The content and its meta, or nil."
  @callback get(Scope.t(), ref :: String.t()) :: %{content: binary(), meta: map()} | nil

  @doc "Destroys the file key: the content becomes unreadable."
  @callback shred(Scope.t(), ref :: String.t()) :: :ok

  @doc "Refs whose retention ended at `now` (legal hold excluded)."
  @callback list_expired(Scope.t(), now :: DateTime.t()) :: [String.t()]

  @doc "Removes every file of the scope's network and its key (a deleted network). Idempotent."
  @callback purge(Scope.t()) :: :ok
end
