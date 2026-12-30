defmodule Tejente.Shared do
  @moduledoc """
  Shared kernel: value object helpers and the ports (behaviours) every bounded
  context relies on. Pure Elixir, no infrastructure dependencies.
  """
  use Boundary, deps: [Logger], exports: :all, type: :strict
end
