defmodule Tejente.Knowledge.Follows.Domain do
  @moduledoc """
  Pure domain of the workflow subscriptions (ADR-125): a person follows the changes of one workflow by
  e-mail. Not the subscriptions to claims, areas and queries, which are another mechanism (ADR-012).
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
