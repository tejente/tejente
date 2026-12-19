defmodule Tejente.Knowledge.Entities.Domain.DestinationPurger do
  @moduledoc """
  What leaves the network with an entity that points at it (SPRINT-027): the module that keeps arrows to
  entities (`pointers`) retires them inside the transaction of the deletion, so that when it ends no personal
  data of them is left. `deps` are the ports of the network; a synchronous port and not an event on purpose.
  """
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type purged :: %{
          pointers: [%{id: String.t(), area: String.t(), unlinked: [map()]}],
          revisions: [String.t()]
        }

  @doc "The areas whose writers the deletion has to lock out: those of what points at these entities."
  @callback areas(deps :: term(), Tx.reader(), entity_ids :: [String.t()]) :: [String.t()]

  @doc "Retires and empties everything that points at these entities. Returns what it touched."
  @callback purge(deps :: term(), Tx.t(), %{
              entities: [String.t()],
              by: String.t(),
              at: DateTime.t()
            }) :: purged()
end
