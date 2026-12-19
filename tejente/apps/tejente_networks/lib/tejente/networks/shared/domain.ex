defmodule Tejente.Networks.Shared.Domain do
  @moduledoc "Domain concepts shared by the modules of the Networks context."
  use Boundary, top_level?: true, type: :strict, deps: [Tejente.Shared], exports: :all
end
