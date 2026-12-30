defmodule Tejente.Knowledge.Cases.Application do
  @moduledoc """
  Use cases of cases (ADR-081, ADR-087): start (also by a form submission, `FromForm`), search, get, attach, detach, cancel, resume, status and phase-times, and `Closing`, what closing the
  work of a phase does (the port of the work domain).
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Cases.Domain,
      Tejente.Knowledge.Forms.Domain,
      Tejente.Knowledge.Forms.Application,
      Tejente.Knowledge.ExternalSystems.Domain,
      Tejente.Knowledge.Workflows.Domain,
      Tejente.Knowledge.Workflows.Application,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Work.Application,
      Tejente.Knowledge.Handoffs.Application,
      Tejente.Knowledge.Documents.Application,
      Tejente.Knowledge.Documents.Domain,
      Tejente.Knowledge.Entities.Application,
      Tejente.Knowledge.Entities.Domain,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Pointers.Application,
      Tejente.KnowledgeContracts,
      Logger
    ],
    exports: :all
end
