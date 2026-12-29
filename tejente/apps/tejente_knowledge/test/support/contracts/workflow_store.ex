defmodule Tejente.Knowledge.Test.Contracts.WorkflowStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "WorkflowStore workflows" do
          test "CT5 gives back the workflow it was given, whole, and nil for one it does not hold" do
            a = adapters()

            rich =
              workflow("f1",
                state: :archived,
                archived_by: "luis",
                archived_at: day(3),
                reason: "replaced",
                updated_at: day(3)
              )

            write(a, &(:ok = a.d.workflows.save(&1, rich)))

            assert same_instants(a.d.workflows.get(a.d.scope, "f1")) == same_instants(rich)
            assert a.d.workflows.get(a.d.scope, "nope") == nil
          end

          test "CT5 lists the workflows in creation order, by area and by state, keeping a replaced one in place" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.workflows.save(tx, workflow("f3"))
              :ok = a.d.workflows.save(tx, workflow("f1", area: "projects", state: :active))
              :ok = a.d.workflows.save(tx, workflow("f4", state: :rejected))
              :ok = a.d.workflows.save(tx, workflow("f2", area: "building"))
            end)

            write(a, &(:ok = a.d.workflows.save(&1, workflow("f3", state: :active))))

            list = &(a.d.workflows.list(a.d.scope, &1) |> ids())
            assert list.(%{}) == ~w(f3 f1 f4 f2)
            assert list.(%{areas: nil, states: nil}) == ~w(f3 f1 f4 f2)
            assert list.(%{areas: ["regulations", "building"]}) == ~w(f3 f4 f2)
            assert list.(%{states: [:active, :rejected]}) == ~w(f3 f1 f4)
            assert list.(%{areas: ["regulations"], states: [:active]}) == ~w(f3)
            assert list.(%{areas: []}) == []
            assert list.(%{states: []}) == []
          end

          test "CT5 holds one proposed or active workflow in an area, and discards a refused write" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok = a.d.workflows.save(tx, workflow("f1", state: :active))
              :ok = a.d.workflows.save(tx, workflow("f2", state: :archived))
              :ok = a.d.workflows.save(tx, workflow("f3", state: :rejected))
            end)

            assert_refused(a, "workflows_one_per_area", fn tx ->
              :ok = a.d.workflows.save(tx, workflow("f4", area: "projects"))
              :ok = a.d.workflows.save(tx, workflow("f5"))
            end)

            assert_refused(
              a,
              "workflows_one_per_area",
              &(:ok = a.d.workflows.save(&1, workflow("f2", state: :active)))
            )

            assert a.d.workflows.list(s, %{}) |> ids() == ~w(f1 f2 f3)

            write(a, fn tx ->
              :ok = a.d.workflows.save(tx, workflow("f1", state: :archived))
              :ok = a.d.workflows.save(tx, workflow("f5"))
            end)

            assert a.d.workflows.list(s, %{states: [:proposed, :active]}) |> ids() == ~w(f5)
          end
        end
      end,
      # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "WorkflowStore versions" do
          test "CT5 gives back the version it was given, whole, and nil for one it does not hold" do
            a = adapters()

            rich =
              workflow_version("v1",
                description: "How we do it",
                state: :rejected,
                decided_by: "luis",
                decided_at: day(2),
                reason: "no",
                phases: [
                  phase("draft",
                    next: "review",
                    branches: [%{to: "review", when: "done"}],
                    requires_approval: true,
                    expected_time: "PT2H",
                    blocked_exit: "review",
                    on_overdue: %{notify: "role:partner"},
                    blocked_handoff: %{to: "luis"}
                  ),
                  phase("review")
                ]
              )

            write(a, &(:ok = a.d.workflows.save_version(&1, rich)))

            assert same_instants(a.d.workflows.get_version(a.d.scope, "v1")) ==
                     same_instants(rich)

            assert a.d.workflows.get_version(a.d.scope, "nope") == nil
          end

          test "XN1 keeps the notifies of a version, by every read, and replaces them" do
            a = adapters()
            s = a.d.scope

            notifies = [
              %{system: "extsys_a", events: [%{event: "case.started", phases: nil}]},
              %{system: "extsys_b", events: [%{event: "work.closed", phases: ["draft"]}]}
            ]

            write(a, fn tx ->
              :ok =
                a.d.workflows.save_version(tx, workflow_version("v1", notifies: notifies))

              :ok =
                a.d.workflows.save_version(tx, workflow_version("v2", workflow_id: "f2"))
            end)

            assert a.d.workflows.get_version(s, "v1").notifies == notifies
            assert [%{notifies: ^notifies}] = a.d.workflows.versions(s, "f1")
            assert [%{notifies: ^notifies}, %{notifies: []}] = a.d.workflows.list_versions(s, %{})

            write(a, &(:ok = a.d.workflows.save_version(&1, workflow_version("v1"))))
            assert a.d.workflows.get_version(s, "v1").notifies == []
          end

          test "XP15 keeps which phases are done by a system, by every read, and saves them again" do
            a = adapters()
            s = a.d.scope

            phases = [
              phase("draft", responsible: %{person: "ana"}),
              phase("build", responsible: %{system: "extsys_a"})
            ]

            version = workflow_version("v1", phases: phases)
            write(a, &(:ok = a.d.workflows.save_version(&1, version)))

            assert a.d.workflows.get_version(s, "v1").phases == phases
            assert [%{phases: ^phases}] = a.d.workflows.versions(s, "f1")
            assert [%{phases: ^phases}] = a.d.workflows.list_versions(s, %{})
          end

          test "CT5 gives the versions of a workflow by number and lists them in creation order" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok = a.d.workflows.save_version(tx, workflow_version("va", number: 2))

              :ok =
                a.d.workflows.save_version(
                  tx,
                  workflow_version("vd", workflow_id: "f2", area: "projects", state: :approved)
                )

              :ok =
                a.d.workflows.save_version(
                  tx,
                  workflow_version("vc", number: 1, state: :approved)
                )

              :ok =
                a.d.workflows.save_version(
                  tx,
                  workflow_version("vb", number: 10, state: :rejected)
                )
            end)

            write(
              a,
              &(:ok =
                  a.d.workflows.save_version(
                    &1,
                    workflow_version("va", number: 2, state: :approved)
                  ))
            )

            assert a.d.workflows.versions(s, "f1") |> ids() == ~w(vc va vb)
            assert a.d.workflows.versions(s, "f2") |> ids() == ~w(vd)
            assert a.d.workflows.versions(s, "nope") == []
            assert a.d.workflows.get_version(s, "va").state == :approved

            list = &(a.d.workflows.list_versions(s, &1) |> ids())
            assert list.(%{}) == ~w(va vd vc vb)
            assert list.(%{areas: nil, states: nil}) == ~w(va vd vc vb)
            assert list.(%{areas: ["regulations"]}) == ~w(va vc vb)
            assert list.(%{states: [:approved]}) == ~w(va vd vc)
            assert list.(%{areas: ["projects"], states: [:approved]}) == ~w(vd)
            assert list.(%{areas: []}) == []
            assert list.(%{states: []}) == []
          end

          test "CT5 holds one pending version and one of each number in a workflow" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok = a.d.workflows.save_version(tx, workflow_version("vb"))

              :ok =
                a.d.workflows.save_version(tx, workflow_version("v9", workflow_id: "f2"))
            end)

            assert_refused(a, "workflow_versions_one_pending", fn tx ->
              :ok =
                a.d.workflows.save_version(
                  tx,
                  workflow_version("v2", number: 2, state: :approved)
                )

              :ok = a.d.workflows.save_version(tx, workflow_version("va", number: 3))
            end)

            assert_refused(
              a,
              "workflow_versions_number",
              &(:ok =
                  a.d.workflows.save_version(&1, workflow_version("v4", state: :approved)))
            )

            assert a.d.workflows.versions(s, "f1") |> ids() == ~w(vb)

            write(a, fn tx ->
              :ok = a.d.workflows.save_version(tx, workflow_version("vb", state: :approved))
              :ok = a.d.workflows.save_version(tx, workflow_version("va", number: 3))
            end)

            assert a.d.workflows.versions(s, "f1") |> ids() == ~w(vb va)
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "WorkflowStore transactions and networks" do
          test "CT5 reads inside a transaction what it wrote, and discards all of it when it fails" do
            a = adapters()
            s = a.d.scope
            write(a, &(:ok = a.d.workflows.save(&1, workflow("f1"))))

            assert_raise RuntimeError, "boom", fn ->
              write(a, fn tx ->
                :ok = a.d.workflows.save(tx, workflow("f1", state: :active))
                :ok = a.d.workflows.save(tx, workflow("f2", area: "projects"))
                :ok = a.d.workflows.save_version(tx, workflow_version("v1"))

                assert a.d.workflows.get(tx, "f1").state == :active
                assert a.d.workflows.list(tx, %{}) |> ids() == ~w(f1 f2)
                assert a.d.workflows.get_version(tx, "v1").id == "v1"
                assert a.d.workflows.versions(tx, "f1") |> ids() == ~w(v1)
                assert a.d.workflows.list_versions(tx, %{}) |> ids() == ~w(v1)
                raise "boom"
              end)
            end

            assert a.d.workflows.get(s, "f1").state == :proposed
            assert a.d.workflows.list(s, %{}) |> ids() == ~w(f1)
            assert a.d.workflows.list_versions(s, %{}) == []
          end

          test "CT5 keeps the workflows of each network apart" do
            a = adapters()
            s = a.d.scope
            other = other_scope(a)

            write(a, fn tx ->
              :ok = a.d.workflows.save(tx, workflow("f1"))
              :ok = a.d.workflows.save_version(tx, workflow_version("v1"))
            end)

            assert a.d.workflows.get(other, "f1") == nil
            assert a.d.workflows.list(other, %{}) == []
            assert a.d.workflows.get_version(other, "v1") == nil
            assert a.d.workflows.versions(other, "f1") == []
            assert a.d.workflows.list_versions(other, %{}) == []

            tx = Tejente.Knowledge.Shared.Domain.Tx.new(other, ["regulations"])
            :ok = a.d.workflows.save(tx, workflow("f1", state: :active))
            :ok = a.d.workflows.save_version(tx, workflow_version("v1"))

            assert a.d.workflows.get(s, "f1").state == :proposed
            assert a.d.workflows.get(other, "f1").state == :active
          end
        end
      end
    ]
  end
end
