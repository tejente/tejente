defmodule Tejente.Knowledge.Shared.Domain.Tx do
  @moduledoc """
  Handle of a running unit of work (ADR-004/005). It carries the
  network and the areas whose locks are held, sorted (the lock order).

  - Reads with a `Tx` see the transaction's own writes and lock the rows they
    return (claims, gaps, disputes, import jobs; ADR-017).
  - Writes require a `Tx`. `handle` is opaque: only adapters know what it is.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @enforce_keys [:network_id, :areas]
  defstruct [:network_id, :areas, :handle]

  @type t :: %__MODULE__{network_id: Scope.network_id(), areas: [String.t()], handle: term()}

  @typedoc "What a read takes: a scope outside transactions, a `Tx` inside them."
  @type reader :: Scope.t() | t()

  @spec new(Scope.t(), [String.t()], term()) :: t()
  def new(%Scope{network_id: network_id} = scope, areas, handle \\ nil) when is_list(areas) do
    %__MODULE__{
      network_id: network_id,
      areas: areas |> Enum.uniq() |> Enum.sort(),
      handle: handle || scope.handle
    }
  end

  @spec network_id(reader()) :: Scope.network_id()
  def network_id(%Scope{network_id: id}), do: id
  def network_id(%__MODULE__{network_id: id}), do: id

  @doc "The scope a transaction belongs to (to read outside it, or to call ports that take a scope)."
  @spec scope(reader()) :: Scope.t()
  def scope(%Scope{} = scope), do: scope

  def scope(%__MODULE__{network_id: id, handle: handle}),
    do: %Scope{network_id: id, handle: handle}
end
