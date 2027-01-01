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
  holds on works are released (NI7). `:deleted` once somebody else deleted the network (NI9).
  """
  @callback insert(Scope.t(), Fence.t(), collection :: String.t(), [map()], agents :: MapSet.t()) ::
              :ok | :lost | :deleted

  @doc """
  Runs `activate` with the network locked, once it has `counts` rows of each collection and was not deleted, and
  opens it when that answers `{:ok, ...}`. An import that is not whole never opens (NI9).
  """
  @callback open(Scope.t(), Fence.t(), counts :: %{String.t() => non_neg_integer()}, (-> result)) ::
              result | :lost | :deleted | :incomplete
            when result: term()

  @doc "Opens a network whose activation was done and not recorded here; does nothing to any other."
  @callback opened(Scope.t(), job :: String.t()) :: :ok

  @doc """
  Purges what the import wrote and frees its id: `rows` with the fence locked, `contents` with no transaction
  open and the id still taken, and the id last. A server that lost the fence stops at the next of the three.
  """
  @callback destroy(Scope.t(), Fence.t(), rows :: (-> :ok), contents :: (-> :ok)) :: :ok | :lost

  @doc "Whether the fence is still held and the network not deleted."
  @callback held(Scope.t(), Fence.t()) :: :ok | :lost | :deleted

  @doc ~s(Which indexes are still to be rebuilt \(`"words"`, `"meaning"`\) or nil.)
  @callback set_indexing(Scope.t(), String.t() | nil) :: :ok
end
