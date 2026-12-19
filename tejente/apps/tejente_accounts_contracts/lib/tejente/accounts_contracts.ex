defmodule Tejente.AccountsContracts do
  @moduledoc "Public language of the Accounts context: events other contexts may consume."
  use Boundary, deps: [Tejente.Shared], exports: :all, type: :strict
end
