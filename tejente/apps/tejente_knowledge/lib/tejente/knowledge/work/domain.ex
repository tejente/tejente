defmodule Tejente.Knowledge.Work.Domain do
  @moduledoc "Pure domain of work (request 17): a thing somebody has to do, in an area, with people assigned."
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Knowledge.Shared.Domain, Tejente.KnowledgeContracts],
    exports: :all
end
