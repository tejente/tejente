defmodule Tejente.Knowledge.Test.Contracts.DependencyStoreContract do
  @moduledoc false

  defmacro __using__(_opts), do: [stored(), due()]

  defp stored do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "DependencyStore" do
        defp save_works(a, works) do
          write(a, fn tx ->
            for {id, state} <- works, do: :ok = a.d.work.save(tx, work(id, state: state))
          end)
        end

        defp save_deps(a, deps),
          do: write(a, fn tx -> for dep <- deps, do: :ok = a.d.dependencies.save(tx, dep) end)

        defp deps_of(a, ids),
          do:
            a.d.scope
            |> a.d.dependencies.of_works(ids)
            |> Enum.map(&{&1.work_id, &1.depends_on})

        test "WK30 gives back a dependency as it was written and the dependencies of many works, in order" do
          a = adapters()

          told =
            dependency("w1", "w2",
              added_by: "marta",
              removed_by: "ana",
              removed_at: day(4),
              freed_by: "ana",
              stuck_told_at: day(5),
              owes_free: true,
              added_reason: "waits for the text",
              removed_reason: "no longer",
              told_to: ["ana", "role:site-manager"]
            )

          save_deps(a, [told, dependency("w1", "w3"), dependency("w4", "w2")])

          [first | _] = a.d.dependencies.of_works(a.d.scope, ["w1"])
          assert same_instants(first) == same_instants(told)
          assert deps_of(a, ["w1"]) == [{"w1", "w2"}, {"w1", "w3"}]
          assert deps_of(a, ["w4", "w1"]) == [{"w1", "w2"}, {"w1", "w3"}, {"w4", "w2"}]
          assert deps_of(a, []) == []
          assert deps_of(a, ["nope"]) == []

          # saving it again changes it in its place
          save_deps(a, [%{told | owes_free: false}])
          assert [%{owes_free: false}, _] = a.d.dependencies.of_works(a.d.scope, ["w1"])
          assert deps_of(a, ["w1"]) == [{"w1", "w2"}, {"w1", "w3"}]
        end

        test "WK32 the dependents and the waiters of a work are those of the dependencies that stand" do
          a = adapters()

          save_works(
            a,
            for(id <- ~w(w1 w2 w3 w4), do: {id, :open}) ++
              [{"w0", :done}, {"w5", :in_progress}]
          )

          save_deps(a, [
            # a closed work is told nothing more
            dependency("w0", "w9", owes_free: true),
            dependency("w5", "w7", owes_free: true),
            dependency("w1", "w9"),
            dependency("w2", "w9", removed_at: day(3)),
            # taken off and still owing: somebody has to be told
            dependency("w3", "w9", removed_at: day(3), owes_free: true),
            dependency("w4", "w8")
          ])

          assert a.d.dependencies.dependents(a.d.scope, "w9") |> Enum.map(& &1.work_id) == [
                   "w0",
                   "w1"
                 ]

          assert a.d.dependencies.waiters(a.d.scope, ["w9"], 10) == ["w1", "w3"]
          assert a.d.dependencies.waiters(a.d.scope, ["w9", "w8"], 10) == ["w1", "w3", "w4"]
          assert a.d.dependencies.waiters(a.d.scope, ["w9"], 1) == ["w1"]
          assert a.d.dependencies.waiters(a.d.scope, ["w7"], 10) == ["w5"]
          assert a.d.dependencies.waiters(a.d.scope, [], 10) == []
        end

        test "WK31 gives the edges that can be reached from some works, over what stands" do
          a = adapters()

          save_deps(a, [
            dependency("a", "b"),
            dependency("b", "c"),
            dependency("c", "a"),
            dependency("b", "x", removed_at: day(3)),
            dependency("z", "a")
          ])

          assert a.d.dependencies.reachable(a.d.scope, ["a"]) |> Enum.sort() ==
                   [{"a", "b"}, {"b", "c"}, {"c", "a"}]

          assert a.d.dependencies.reachable(a.d.scope, ["x"]) == []
          assert a.d.dependencies.reachable(a.d.scope, []) == []
        end
      end
    end
  end

  defp due do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "DependencyStore, what is due and whose" do
        test "WK36 what is due is a work with something to tell, and no other" do
          a = adapters()

          save_works(a, [
            {"done", :done},
            {"open", :open},
            {"bad", :rejected},
            {"old", :obsolete},
            {"free", :open},
            {"waits", :open},
            {"started", :in_progress},
            {"stuck", :open},
            {"stuck-old", :open},
            {"stuck-started", :in_progress},
            {"told", :open},
            {"off-told", :open},
            {"unowed", :open},
            {"gone-dep", :open}
          ])

          save_deps(a, [
            dependency("free", "done", owes_free: true),
            dependency("waits", "done", owes_free: true),
            dependency("waits", "open", owes_free: true),
            # its debt has to be cleared, with nobody to tell
            dependency("started", "done", owes_free: true),
            dependency("stuck", "bad", owes_free: true),
            dependency("stuck-old", "old", owes_free: true),
            dependency("stuck-started", "bad", owes_free: true),
            dependency("told", "bad", owes_free: true, stuck_told_at: day(3)),
            # the stuck one that was told and then taken off leaves it free
            dependency("off-told", "bad",
              owes_free: true,
              stuck_told_at: day(3),
              removed_at: day(4)
            ),
            # resolved: its work was done, so it never gets stuck
            dependency("unowed", "bad"),
            dependency("gone-dep", "nowhere", owes_free: true)
          ])

          assert a.d.dependencies.due(a.d.scope, 10) ==
                   ~w(free gone-dep off-told started stuck stuck-old)

          assert a.d.dependencies.due(a.d.scope, 2) == ~w(free gone-dep)
        end

        test "WK39 one network never reads the dependencies of another" do
          a = adapters()
          save_works(a, [{"w1", :open}, {"w2", :done}])
          save_deps(a, [dependency("w1", "w2", owes_free: true)])
          other = other_scope(a)

          assert a.d.dependencies.of_works(other, ["w1"]) == []
          assert a.d.dependencies.dependents(other, "w2") == []
          assert a.d.dependencies.waiters(other, ["w2"], 10) == []
          assert a.d.dependencies.reachable(other, ["w1"]) == []
          assert a.d.dependencies.due(other, 10) == []
        end

        test "WK39 a unit of work that fails leaves no dependency" do
          a = adapters()

          assert_raise RuntimeError, fn ->
            write(a, fn tx ->
              :ok = a.d.dependencies.save(tx, dependency("w1", "w2"))
              assert length(a.d.dependencies.of_works(tx, ["w1"])) == 1
              raise "boom"
            end)
          end

          assert deps_of(a, ["w1"]) == []
        end
      end
    end
  end
end
