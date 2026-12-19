defmodule Tejente.KnowledgeContracts do
  @moduledoc "Public language of the Knowledge context: events other contexts may consume."
  use Boundary, deps: [Tejente.Shared], exports: :all, type: :strict
end
