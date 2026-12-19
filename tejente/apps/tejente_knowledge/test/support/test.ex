defmodule Tejente.Knowledge.Test do
  @moduledoc "Boundary for test-only support code (mothers, cases, fakes)."
  use Boundary, top_level?: true, check: [in: false, out: false]
end
