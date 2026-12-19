defmodule Tejente.Shared.InMemoryTransaction do
  @moduledoc "Transaction adapter for unit tests: just runs the function."
  @behaviour Tejente.Shared.Transaction

  @impl true
  def run(fun), do: fun.()
end
