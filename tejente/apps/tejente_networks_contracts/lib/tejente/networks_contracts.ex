defmodule Tejente.NetworksContracts do
  @moduledoc "Public language of the Networks context: events other contexts may consume."
  use Boundary, deps: [Tejente.Shared], exports: :all, type: :strict
end
