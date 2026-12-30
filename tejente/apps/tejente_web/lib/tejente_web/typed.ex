defmodule TejenteWeb.Typed do
  @moduledoc """
  What people wrote in a form, sent or not (FM32). The report of a process that dies prints its state:
  this one prints none of the values.
  """
  @derive {Inspect, only: []}
  defstruct values: %{}
end
