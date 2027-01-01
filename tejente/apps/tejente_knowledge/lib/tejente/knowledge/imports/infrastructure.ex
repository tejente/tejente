defmodule Tejente.Knowledge.Imports.Infrastructure do
  @moduledoc "Adapters of the ports of Tejente.Knowledge.Imports."
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Infrastructure,
      Tejente.Knowledge.Imports.Domain,
      Tejente.Knowledge.Claims.Domain,
      Tejente.Knowledge.Disputes.Domain,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Cases.Domain,
      Tejente.Knowledge.Ingest.Domain,
      Tejente.Knowledge.Workflows.Domain,
      Tejente.Knowledge.Forms.Domain,
      Tejente.Knowledge.Follows.Domain,
      Tejente.Knowledge.Subscriptions.Domain,
      Tejente.Knowledge.Skills.Domain,
      Tejente.Knowledge.Pointers.Domain,
      Tejente.Knowledge.Entities.Domain,
      Tejente.Knowledge.Handoffs.Domain,
      Tejente.Knowledge.AccessRequests.Domain,
      Tejente.Knowledge.ExternalSystems.Domain,
      Tejente.Knowledge.ExternalSystems.Infrastructure
    ],
    exports: :all
end
