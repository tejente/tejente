defmodule Tejente.Knowledge.Entities.Application do
  @moduledoc "Use cases of entities (ADR-060): create, update, get, search, link, unlink, merge and the types of an area."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Entities.Domain,
      Tejente.Knowledge.Pointers.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
