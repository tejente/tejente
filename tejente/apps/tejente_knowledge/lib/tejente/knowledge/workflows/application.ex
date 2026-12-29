defmodule Tejente.Knowledge.Workflows.Application do
  @moduledoc "Use cases of workflow templates (ADR-080): create, update, get, list, systems and archive; approving or rejecting a version is `decide`."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Workflows.Domain,
      Tejente.Knowledge.ExternalSystems.Domain,
      Tejente.Knowledge.Follows.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
