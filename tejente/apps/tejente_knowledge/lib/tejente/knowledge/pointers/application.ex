defmodule Tejente.Knowledge.Pointers.Application do
  @moduledoc "Use cases of pointers (ADR-061, ADR-063): propose, get, search, update, revise, link, retire, verify and the health process; approving or rejecting is `decide`."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Entities.Domain,
      Tejente.Knowledge.Skills.Domain,
      Tejente.Knowledge.Pointers.Domain,
      # the notices of a broken or stale pointer are a handoff and, unanswered, a gap (ADR-063)
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Handoffs.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
