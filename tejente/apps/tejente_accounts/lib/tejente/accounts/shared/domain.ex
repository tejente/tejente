defmodule Tejente.Accounts.Shared.Domain do
  @moduledoc "Domain concepts shared by the modules of the Accounts context."
  use Boundary, top_level?: true, type: :strict, deps: [Tejente.Shared], exports: :all
end
