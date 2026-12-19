defmodule Tejente.Knowledge.Pending.Application.Query do
  @moduledoc """
  Whose pending things are asked for: the `actor`, the calling `key` (`%{id, name}`) and the ids of the keys
  its owner offers (`available`, HO4), the `areas` it sees, the source `permissions` the caller holds and
  the time of the network.
  """
  alias Tejente.Knowledge.Shared.Application.ReviewQueue

  @enforce_keys [:actor, :key, :areas, :now]
  defstruct [:actor, :key, :areas, :now, available: [], permissions: []]

  @type t :: %__MODULE__{}

  @doc "Whether the caller may read what needs `permission`."
  def may?(%__MODULE__{permissions: held}, permission), do: permission in held

  @doc "The visible areas where the actor may take `action`."
  def deciding(d, %__MODULE__{} = q, action),
    do: ReviewQueue.may(d, q.actor, Enum.map(q.areas, &%{id: &1}), action)
end
