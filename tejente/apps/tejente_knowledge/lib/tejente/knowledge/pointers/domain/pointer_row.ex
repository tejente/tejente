defmodule Tejente.Knowledge.Pointers.Domain.PointerRow do
  @moduledoc """
  A pointer as a list reads it to decide who knows of it, whether it passes the filters and where it goes in
  the order, without loading it (PF34). It is not a `Pointer`: a field it does not hold raises instead of
  reading empty. Its `area`, `destination`, `state` and `proposer` say who sees it; its health and its dates
  say which health it has now.
  """
  @fields [
    :id,
    :area,
    :state,
    :destination,
    :proposer,
    :name,
    :description,
    :health,
    :last_verified_at,
    :decided_at,
    :created_at
  ]

  @enforce_keys @fields
  defstruct @fields

  @type t :: %__MODULE__{}

  @doc "The row of a pointer."
  @spec of(Tejente.Knowledge.Pointers.Domain.Pointer.t()) :: t()
  def of(pointer), do: struct!(__MODULE__, Map.take(pointer, @fields))
end
