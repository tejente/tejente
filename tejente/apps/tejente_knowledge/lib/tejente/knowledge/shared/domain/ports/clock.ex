defmodule Tejente.Knowledge.Shared.Domain.Ports.Clock do
  @moduledoc """
  Time of the core. Takes the scope so each test has its own
  fixed clock; production uses `Tejente.Shared.Clock.utc_now/0` through its adapter.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @doc "The current time, UTC."
  @callback now(Scope.t()) :: DateTime.t()
end
