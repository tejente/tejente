defmodule TejenteWeb.Hidden do
  @moduledoc """
  A secret (an invitation link or its token) as it is kept in the state of a process or sent between two:
  whatever prints it, a crash report included, shows nothing of it. Read it with `value`, where it is used.
  """
  @derive {Inspect, except: [:value]}
  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: t()
  def new(value), do: %__MODULE__{value: value}
end
