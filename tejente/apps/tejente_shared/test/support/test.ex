defmodule Tejente.Shared.Test do
  @moduledoc "Boundary for test-only support code."
  use Boundary, top_level?: true, check: [in: false, out: false]
end
