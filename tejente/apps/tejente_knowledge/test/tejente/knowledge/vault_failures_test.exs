defmodule Tejente.Knowledge.VaultFailuresTest do
  # CU33 to CU35 over the in-memory world.
  use ExUnit.Case, async: true
  use Tejente.Knowledge.Test.VaultFailureCases

  alias Tejente.Knowledge.Shared.Application.VaultStore
  alias Tejente.Knowledge.Test.InMemory.UnitOfWork

  # without the lock a retirement could shred between the check that the content is there and the commit
  test "CU34 each of the four records its content under the vault lock" do
    for run <- [
          fn d -> Deposit.run(d, "pedro", deposit_cmd()) end,
          fn d ->
            stage!(d, @content)
            CompleteUpload.run(d, "pedro", complete_cmd())
          end,
          fn d -> Ingest.run(d, "pedro", keep_cmd()) end,
          fn d -> Ingest.run(d, "pedro", read_cmd()) end,
          fn d -> Propose.run(d, "marta", propose_cmd()) end,
          fn d -> Propose.run(d, "pedro", propose_cmd(%{area: "building-solutions"})) end
        ] do
      %{d: d, env: env} = start()
      UnitOfWork.record_locks(env)

      assert {:ok, _} = run.(d)
      assert [_ | _] = locks = UnitOfWork.locks(env)
      for areas <- locks, do: assert(VaultStore.lock() in areas)
    end
  end

  defp world(opts), do: Tejente.Knowledge.Test.Fixture.setup(opts)

  defp down(_store), do: {:error, :down}
end
