defmodule Tejente.Knowledge.Entities.Domain.EntityPurge do
  @moduledoc """
  Purging what an entity and its exclusive claims left behind in the rest of the network (SPRINT-023, EN21).
  One call inside the transaction of the deletion: every table that keeps text derived from those claims or
  from the entity is cleaned in the same unit of work, so there is no moment in which the claim is gone and
  its text is not. The inventory of the tables, one by one, is in the plan (`docs/plans/2026-12-17-entities.md`)
  and `inventory/0` of the adapter; a test fails when a tenant table is in neither list.

  What can be removed is removed; what cannot be rewritten without breaking the chain of events (`events`: the
  history of the other streams reads them in order) is replaced by a neutral payload with no text.
  """
  alias Tejente.Knowledge.Shared.Domain.Tx

  @typedoc """
  What to purge: the ids of the entities (and of the redirections they left), the ids of the claims, the
  texts of those claims (text and excerpt of the source), which examples of an area carry without an id, and
  the names of the entities (name, aliases and external identifier, folded as `Entity.fold/1` does), which
  what the network captured by itself (the questions asked, the gaps a search predicted) carries. `pointers`
  and `revisions` are those `DestinationPurger` emptied: what names them (events, notices, results, the
  gaps their health opened) goes too.
  """
  @type request :: %{
          required(:entities) => [String.t()],
          required(:claims) => [String.t()],
          required(:texts) => [String.t()],
          required(:names) => [String.t()],
          optional(:pointers) => [String.t()],
          optional(:revisions) => [String.t()]
        }

  @doc """
  Cleans every table. Returns `%{rows: ..., gaps: ...}`: how many rows each table lost or rewrote, by table
  name, only those that changed (the evidence of the purge), and the ids of the predicted gaps that were
  deleted because their question named the entity.
  """
  @callback purge(Tx.t(), request()) :: %{
              rows: %{String.t() => non_neg_integer()},
              gaps: [String.t()]
            }
end
