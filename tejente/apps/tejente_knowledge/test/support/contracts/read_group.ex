defmodule Tejente.Knowledge.Test.Contracts.ReadGroupContract do
  @moduledoc "The contract of the read group port (PF38)."

  defmacro __using__(_opts) do
    quote do
      describe "contract › ReadGroup" do
        test "PF38 answers what the work answers and reads the same as outside it" do
          a = adapters()

          assert a.d.reads.run(a.d.scope, fn -> a.d.network_status.status(a.d.scope) end) ==
                   a.d.network_status.status(a.d.scope)
        end
      end
    end
  end
end
