defmodule Tejente.Knowledge.Shared.Domain.SuspicionCause do
  @moduledoc """
  Why a claim is suspect: `{root, origin, ref}` (ADR-005). Identified by the root
  claim AND the origin, so resolving one origin never clears another.
  """
  @enforce_keys [:root, :origin]
  defstruct [:root, :origin, :ref]

  @type origin :: :change | :archive | :expiry | :dispute | :source_changed
  @type t :: %__MODULE__{root: String.t(), origin: origin(), ref: String.t() | nil}
  @type matcher :: (t() -> boolean())

  @origins [:change, :archive, :expiry, :dispute, :source_changed]

  @spec origins() :: [origin()]
  def origins, do: @origins

  @spec new(String.t(), origin(), String.t() | nil) :: t()
  def new(root, origin, ref \\ nil) when is_binary(root) and origin in @origins,
    do: %__MODULE__{root: root, origin: origin, ref: ref}

  @spec same?(t(), t()) :: boolean()
  def same?(%__MODULE__{} = a, %__MODULE__{} = b),
    do: a.root == b.root and a.origin == b.origin and a.ref == b.ref

  @doc "Causes a renewal of `root` resolves: everything except open disputes."
  @spec renewal_of(String.t()) :: matcher()
  def renewal_of(root), do: fn c -> c.root == root and c.origin != :dispute end

  @doc "Causes created by one specific dispute."
  @spec dispute_of(String.t()) :: matcher()
  def dispute_of(dispute_id), do: fn c -> c.origin == :dispute and c.ref == dispute_id end
end
