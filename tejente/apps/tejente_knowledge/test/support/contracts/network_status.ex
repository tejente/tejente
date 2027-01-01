defmodule Tejente.Knowledge.Test.Contracts.NetworkStatusContract do
  @moduledoc false

  # The port takes a scope and no transaction, so there is no rollback to check.
  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.Shared.Domain.Scope

      describe "NetworkStatus" do
        test "CT6 is active for a network it never heard of, and keeps the last status recorded" do
          a = adapters()
          s = a.d.scope
          ghost = Scope.new("ghost", s.handle)

          assert a.d.network_status.status(ghost) == :active
          assert a.d.network_status.indexing(ghost) == nil
          assert a.d.network_status.record(s, :suspended) == :ok
          assert a.d.network_status.status(s) == :suspended
          assert a.d.network_status.status(ghost) == :active
          :ok = a.d.network_status.record(s, :deleted)
          assert a.d.network_status.status(s) == :deleted
          :ok = a.d.network_status.record(s, :active)
          assert a.d.network_status.status(s) == :active
        end

        test "CT6 lists the active networks of the instance, sorted by id" do
          a = adapters()
          s = a.d.scope
          at = &Scope.new(&1, s.handle)
          :ok = a.d.network_status.record(s, :suspended)

          for {id, status} <- [
                {"net-2", :active},
                {"net-10", :active},
                {"net-3", :deleted},
                {"net-1", :active},
                {"net-4", :suspended}
              ],
              do: :ok = a.d.network_status.record(at.(id), status)

          assert a.d.network_status.active_networks(s) == ~w(net-1 net-10 net-2)
          assert a.d.network_status.active_networks(at.("net-3")) == ~w(net-1 net-10 net-2)

          :ok = a.d.network_status.record(at.("net-10"), :suspended)
          :ok = a.d.network_status.record(at.("net-3"), :active)
          assert a.d.network_status.active_networks(s) == ~w(net-1 net-2 net-3)
        end

        test "CT6 refuses a status the table does not take" do
          a = adapters()
          s = a.d.scope
          :ok = a.d.network_status.record(s, :suspended)

          message =
            try do
              a.d.network_status.record(s, :archived)
              "saved"
            rescue
              e -> Exception.message(e)
            end

          assert message =~ "network_status_check"
          assert a.d.network_status.status(s) == :suspended
        end
      end
    end
  end
end
