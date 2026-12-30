defmodule Tejente.Knowledge.Cases.Domain.CaseRow do
  @moduledoc """
  A case as a list reads it to decide whether it passes the filters and where it goes in the order, without
  loading it (PF34). It is not a `Case`: a field it does not hold raises instead of reading empty. Who sees
  it is decided by its `area`, as of a case.
  """
  @fields [:id, :area, :state, :workflow_id, :name, :created_at]

  @enforce_keys @fields
  defstruct @fields

  @type t :: %__MODULE__{}

  @doc "The row of a case."
  @spec of(Tejente.Knowledge.Cases.Domain.Case.t()) :: t()
  def of(c), do: struct!(__MODULE__, Map.take(c, @fields))
end
