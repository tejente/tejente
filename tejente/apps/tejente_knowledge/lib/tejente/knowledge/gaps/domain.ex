defmodule Tejente.Knowledge.Gaps.Domain do
  @moduledoc """
  Pure domain of questions without an answer: reported, predicted, resolved or closed.

  Depends only on `Shared` and `Tejente.Knowledge.Shared.Domain`: never on the domain of
  another module, Ecto or infrastructure.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
