defmodule Tejente.Knowledge.ExternalSystems.Domain do
  @moduledoc """
  Pure domain of external systems (ADR-141): the systems outside Tejente that may receive the cases of a
  network, what each change to one asks for, and the signature of what is sent to them.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain],
    exports: :all
end
