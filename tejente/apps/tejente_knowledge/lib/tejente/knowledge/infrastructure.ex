defmodule Tejente.Knowledge.Infrastructure do
  @moduledoc "Composition of the Ecto adapters of every Knowledge module."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Claims.Application,
      Tejente.Knowledge.Pending.Application,
      Tejente.Knowledge.Pending.Infrastructure,
      Tejente.Knowledge.AccessRequests.Infrastructure,
      Tejente.Knowledge.AccessRequests.Application,
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Documents.Infrastructure,
      Tejente.Knowledge.Handoffs.Application,
      Tejente.Knowledge.Handoffs.Infrastructure,
      Tejente.Knowledge.Disputes.Application,
      Tejente.Knowledge.Ingest.Application,
      Tejente.Knowledge.Pointers.Application,
      Tejente.Knowledge.Workflows.Infrastructure,
      Tejente.Knowledge.Cases.Application,
      Tejente.Knowledge.Cases.Infrastructure,
      Tejente.Knowledge.Subscriptions.Application,
      Tejente.Knowledge.Claims.Infrastructure,
      Tejente.Knowledge.Disputes.Infrastructure,
      Tejente.Knowledge.Gaps.Infrastructure,
      Tejente.Knowledge.Graph.Infrastructure,
      Tejente.Knowledge.Ingest.Infrastructure,
      Tejente.Knowledge.Search.Infrastructure,
      Tejente.Knowledge.Subscriptions.Infrastructure
    ],
    exports: :all
end
