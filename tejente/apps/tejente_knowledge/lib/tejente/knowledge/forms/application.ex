defmodule Tejente.Knowledge.Forms.Application do
  @moduledoc """
  Use cases of the forms of an area (FM, SPRINT-165, ADR-150): create, update, publish, pause and archive;
  get and list; submit; and the bag (submissions, one submission, mark it processed, spam or deleted) with
  the purge of old spam.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Forms.Domain,
      Tejente.Knowledge.Cases.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Workflows.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
