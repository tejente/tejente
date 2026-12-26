defmodule Tejente.Accounts.LegalTexts.Domain do
  @moduledoc false
  use Boundary, top_level?: true, type: :strict, deps: [Tejente.Shared], exports: :all
end
