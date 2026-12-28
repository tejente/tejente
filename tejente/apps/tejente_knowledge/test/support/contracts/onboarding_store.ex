defmodule Tejente.Knowledge.Test.Contracts.OnboardingStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      # the columns keep microseconds
      defp stamp(n), do: %{day(n) | microsecond: {0, 6}}

      describe "OnboardingStore" do
        test "CT6 OG2 keeps when a person first read the guide and first declined, apart" do
          a = adapters()
          s = a.d.scope
          assert a.d.onboarding.get(s, "ana") == nil

          :ok = write(a, &a.d.onboarding.mark_read(&1, "ana", stamp(10)))
          assert a.d.onboarding.get(s, "ana") == %{read_at: stamp(10), declined_at: nil}

          :ok = write(a, &a.d.onboarding.mark_declined(&1, "ana", stamp(11)))
          :ok = write(a, &a.d.onboarding.mark_declined(&1, "ana", stamp(12)))
          :ok = write(a, &a.d.onboarding.mark_read(&1, "ana", stamp(13)))
          assert a.d.onboarding.get(s, "ana") == %{read_at: stamp(10), declined_at: stamp(11)}

          :ok = write(a, &a.d.onboarding.mark_declined(&1, "luis", stamp(11)))
          assert a.d.onboarding.get(s, "luis") == %{read_at: nil, declined_at: stamp(11)}
        end

        test "CT6 OG2 keeps each network apart and rolls back with its transaction" do
          a = adapters()
          s = a.d.scope
          :ok = write(a, &a.d.onboarding.mark_read(&1, "ana", stamp(10)))
          assert a.d.onboarding.get(other_scope(a), "ana") == nil

          assert_raise RuntimeError, fn ->
            write(a, fn tx ->
              :ok = a.d.onboarding.mark_declined(tx, "luis", stamp(10))
              raise "no"
            end)
          end

          assert a.d.onboarding.get(s, "luis") == nil
        end
      end
    end
  end
end
