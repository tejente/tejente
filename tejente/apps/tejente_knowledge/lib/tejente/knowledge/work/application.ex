defmodule Tejente.Knowledge.Work.Application do
  @moduledoc "Use cases of work (request 17): create, get, search, update and close."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Claims.Application,
      Tejente.Knowledge.Claims.Domain,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.ExternalSystems.Domain,
      Tejente.Knowledge.Handoffs.Application,
      Tejente.Knowledge.Handoffs.Domain,
      Tejente.Knowledge.Forms.Application,
      Tejente.Knowledge.Forms.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.KnowledgeContracts,
      Logger
    ],
    exports: :all
end
