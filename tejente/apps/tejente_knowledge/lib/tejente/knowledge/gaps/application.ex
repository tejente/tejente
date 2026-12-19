defmodule Tejente.Knowledge.Gaps.Application do
  @moduledoc """
  Use cases of questions without an answer: reported, predicted, resolved or closed.

  May use the domain of every Knowledge module (one transaction can cross them)
  and the shared application pieces; adapters are injected, never referenced.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Claims.Domain,
      Tejente.Knowledge.Graph.Domain,
      Tejente.Knowledge.Disputes.Domain,
      Tejente.Knowledge.Gaps.Domain,
      Tejente.Knowledge.Subscriptions.Domain,
      Tejente.Knowledge.Ingest.Domain,
      Tejente.Knowledge.Search.Domain,
      Tejente.Knowledge.History.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
