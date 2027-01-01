defmodule Tejente.Knowledge.Imports.Domain.Fence do
  @moduledoc """
  Who may write into a network that is being imported, or destroy it: the import `job` with its current `epoch`,
  which every server that takes the import raises (NI9). A server that lost it does neither.
  """
  @enforce_keys [:job, :epoch]
  defstruct [:job, :epoch]

  @type t :: %__MODULE__{job: String.t(), epoch: pos_integer()}
end
