defmodule Tejente.Knowledge.VaultFailuresTest do
  # CU33 to CU35 over the in-memory world.
  use ExUnit.Case, async: true
  use Tejente.Knowledge.Test.VaultFailureCases

  defp world(opts), do: Tejente.Knowledge.Test.Fixture.setup(opts)

  defp down(_store), do: {:error, :down}
end
