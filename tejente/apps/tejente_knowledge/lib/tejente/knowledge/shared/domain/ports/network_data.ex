defmodule Tejente.Knowledge.Shared.Domain.Ports.NetworkData do
  @moduledoc """
  Everything Knowledge stores about a network (ADR-031, TN10), as one unit that
  can be removed when the network is deleted. The status projection stays: it is
  what answers `:not_found` afterwards.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @doc "Removes every row of the scope's network, in one transaction. Idempotent."
  @callback purge(Scope.t()) :: :ok

  @doc "Whether something of what `purge/1` removes is still there."
  @callback any?(Scope.t()) :: boolean()
end
