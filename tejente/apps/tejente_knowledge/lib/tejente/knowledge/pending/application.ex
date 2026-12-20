defmodule Tejente.Knowledge.Pending.Application do
  @moduledoc """
  `pending` (ADR-072, ADR-073): what waits for an actor and a key, read from the pieces that already hold it,
  or from the tray prepared for the key. It writes nothing but that derived copy. A new kind of pending thing is a `PendingSource` added to `Sources`.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Claims.Application,
      Tejente.Knowledge.Claims.Domain,
      Tejente.Knowledge.Disputes.Domain,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Work.Application,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Handoffs.Application,
      Tejente.Knowledge.Handoffs.Domain,
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Skills.Domain,
      Tejente.Knowledge.AccessRequests.Domain,
      Tejente.Knowledge.Cases.Domain,
      Tejente.Knowledge.AccessRequests.Application,
      Tejente.Knowledge.Pointers.Application,
      Tejente.Knowledge.Pointers.Domain,
      Tejente.Knowledge.Pending.Domain,
      Tejente.Knowledge.Workflows.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
