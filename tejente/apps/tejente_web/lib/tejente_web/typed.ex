defmodule TejenteWeb.Typed do
  @moduledoc """
  What a person typed in a form and has not sent (FM32). The report of a process that dies prints its
  state: this one prints none of the values.
  """
  @derive {Inspect, only: []}
  defstruct values: %{}
end
