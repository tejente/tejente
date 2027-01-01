defmodule Tejente.Knowledge.Imports.Domain.ImportData do
  @moduledoc """
  The rows of `knowledge` an import writes, and what it leaves the network in. Every write is refused, `:lost`,
  to who no longer holds the `Fence`.
  """
  alias Tejente.Knowledge.Imports.Domain.Fence
  alias Tejente.Knowledge.Shared.Domain.Scope

  @doc "The collections, in the order their rows go in."
  @callback collections() :: [String.t()]

  @doc "Takes over the fence for a newer epoch of the same import."
  @callback take(Scope.t(), Fence.t()) :: :ok | :lost

  @doc "Why the lines of `collection` cannot be rows of it, or `:ok`. Nothing is written (NI3)."
  @callback check(network :: String.t(), collection :: String.t(), [map()]) ::
              :ok | {:error, String.t()}

  @doc "Takes the network for the import: `:taken` when anything has its id."
  @callback reserve(Scope.t(), Fence.t()) :: :ok | :taken

  @doc """
  Writes the rows, in their order, as this instance takes them; `agents` are the members who are agents, whose
  holds on works are released (NI7).
  """
  @callback insert(Scope.t(), Fence.t(), collection :: String.t(), [map()], agents :: MapSet.t()) ::
              :ok | :lost

  @doc """
  Runs `remove`, which purges the rows and contents of the network, and frees its id. The fence is held locked
  meanwhile, so a server that lost it removes nothing of what another holds (NI9).
  """
  @callback destroy(Scope.t(), Fence.t(), (-> :ok)) :: :ok | :lost

  @doc "Whether the fence is still held."
  @callback held?(Scope.t(), Fence.t()) :: boolean()

  @doc "Which indexes are still to be rebuilt (`\"words\"`, `\"meaning\"`) or nil."
  @callback set_indexing(Scope.t(), String.t() | nil) :: :ok
end
