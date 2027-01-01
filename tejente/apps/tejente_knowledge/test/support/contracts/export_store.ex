defmodule Tejente.Knowledge.Test.Contracts.ExportStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      # the columns keep microseconds
      defp moment(n), do: %{day(n) | microsecond: {0, 6}}

      defp new_export(id, n),
        do: Tejente.Knowledge.Exports.Domain.Export.new(id, "ana", moment(n))

      defp told(id, action, n),
        do: %{export_id: id, action: action, by: "ana", at: moment(n)}

      defp done(ref, n),
        do: %{ref: ref, size: 10, ready_at: moment(n), expires_at: moment(n + 7)}

      describe "ExportStore" do
        test "CT6 NX1 one export of a network is prepared at a time, and each network apart" do
          a = adapters()
          s = a.d.scope

          assert {:ok, %{id: "export_1"}} =
                   a.d.exports.create(
                     s,
                     new_export("export_1", 1),
                     told("export_1", :requested, 1)
                   )

          assert {:preparing, %{id: "export_1"}} =
                   a.d.exports.create(
                     s,
                     new_export("export_2", 2),
                     told("export_2", :requested, 2)
                   )

          assert [%{id: "export_1", state: :preparing}] = a.d.exports.list(s)
          assert a.d.exports.get(other_scope(a), "export_1") == nil
          assert a.d.exports.list(other_scope(a)) == []

          assert {:ok, _} =
                   a.d.exports.create(
                     other_scope(a),
                     new_export("export_3", 1),
                     told("export_3", :requested, 1)
                   )
        end

        test "CT6 NX8 a lease is of one holder, and only it writes" do
          a = adapters()
          s = a.d.scope
          e = a.d.exports
          {:ok, _} = e.create(s, new_export("export_1", 1), told("export_1", :requested, 1))

          assert {:ok, %{holder: "a", attempts: 1}} = e.claim(s, "export_1", "a", 60)
          assert e.claim(s, "export_1", "b", 60) == :busy
          progress = %{"step" => "files", "done" => 1, "total" => 2}
          assert e.renew(s, "export_1", "a", 60, progress)
          refute e.renew(s, "export_1", "b", 60, progress)
          assert e.add_ref(s, "export_1", "a", "vault_one")
          refute e.add_ref(s, "export_1", "b", "vault_two")
          assert %{progress: ^progress, refs: ["vault_one"]} = e.get(s, "export_1")
          assert e.finish(s, "export_1", "b", done("vault_one", 2)) == :lost
          refute e.fail(s, "export_1", "b", "failed", nil, moment(9))

          :ok = e.release(s, "export_1", "a")
          assert {:ok, %{holder: "b", attempts: 2}} = e.claim(s, "export_1", "b", 60)
          refute e.renew(s, "export_1", "a", 60, progress)
        end

        test "CT6 NX9 a ready one replaces the ready and the failed ones, and a removed one goes" do
          a = adapters()
          s = a.d.scope
          e = a.d.exports

          {:ok, _} = e.create(s, new_export("export_1", 1), told("export_1", :requested, 1))
          {:ok, _} = e.claim(s, "export_1", "a", 60)
          assert e.finish(s, "export_1", "a", done("vault_one", 1)) == {:ok, []}
          assert %{state: :ready, ref: "vault_one", size: 10} = e.get(s, "export_1")

          {:ok, _} = e.create(s, new_export("export_2", 2), told("export_2", :requested, 2))
          {:ok, _} = e.claim(s, "export_2", "a", 60)
          assert e.fail(s, "export_2", "a", "no_space", "no room", moment(9))

          assert %{state: :failed, failure: "no_space", failure_detail: "no room"} =
                   e.get(s, "export_2")

          {:ok, _} = e.create(s, new_export("export_3", 3), told("export_3", :requested, 3))
          {:ok, _} = e.claim(s, "export_3", "a", 60)
          assert {:ok, replaced} = e.finish(s, "export_3", "a", done("vault_three", 3))
          assert Enum.sort(replaced) == ["export_1", "export_2"]
          assert %{state: :removed} = e.get(s, "export_1")

          assert e.remove(s, "export_3", told("export_3", :removed, 4))
          refute e.remove(s, "export_3", told("export_3", :removed, 4))
          assert e.delete(s, "export_3") == :ok
          assert e.get(s, "export_3") == nil
          :ok = e.record(s, told("export_3", :downloaded, 4))
        end

        test "CT6 NX9 the row of a removed export stays while a server holds its lease" do
          a = adapters()
          s = a.d.scope
          e = a.d.exports

          {:ok, _} = e.create(s, new_export("export_1", 1), told("export_1", :requested, 1))
          {:ok, _} = e.claim(s, "export_1", "a", 60)
          assert e.remove(s, "export_1", nil)
          assert e.delete(s, "export_1") == :leased
          refute e.renew(s, "export_1", "a", 60, %{})
          :ok = e.release(s, "export_1", "a")
          assert e.delete(s, "export_1") == :ok
        end
      end
    end
  end
end
