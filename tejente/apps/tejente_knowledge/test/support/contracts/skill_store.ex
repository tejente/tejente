defmodule Tejente.Knowledge.Test.Contracts.SkillStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        alias Tejente.Knowledge.Shared.Domain.DomainError

        describe "SkillStore skills" do
          test "CT5 gives back the skill it was given, whole, by id and by area and name" do
            a = adapters()
            s = a.d.scope

            rich =
              skill("s1",
                name: "facades",
                level: :required,
                audience: %{roles: ["role:partner"], people: ["ana"]},
                archived_at: day(5),
                archived_by: "luis",
                archive_reason: "old",
                history: [%{at: day(1), by: "marta", kind: :created}]
              )

            write(a, fn tx ->
              :ok = a.d.skills.save(tx, rich)
              :ok = a.d.skills.save(tx, skill("s2", area: "projects", name: "facades"))
            end)

            assert same_instants(a.d.skills.get(s, "s1")) == same_instants(rich)

            assert same_instants(a.d.skills.find(s, "regulations", "facades")) ==
                     same_instants(rich)

            assert %{id: "s2", kind: :area} = a.d.skills.find(s, "projects", "facades")
            assert a.d.skills.find(s, "building", "facades") == nil
            assert a.d.skills.find(s, "regulations", "nope") == nil
            assert a.d.skills.get(s, "nope") == nil
          end

          test "CT5 lists the skills in creation order, by area, and replaces one in its place" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.skills.save(tx, skill("s3"))
              :ok = a.d.skills.save(tx, skill("s1", area: "projects"))
              :ok = a.d.skills.save(tx, skill("s2", area: "building"))
            end)

            write(a, &(:ok = a.d.skills.save(&1, skill("s3", level: :recommended))))

            list = &(a.d.skills.list(a.d.scope, &1) |> ids())
            assert list.(%{}) == ~w(s3 s1 s2)
            assert list.(%{areas: nil}) == ~w(s3 s1 s2)
            assert list.(%{areas: ["building", "regulations"]}) == ~w(s3 s2)
            assert list.(%{areas: []}) == []
            assert a.d.skills.get(a.d.scope, "s3").level == :recommended
          end

          test "CT5 keeps one system skill and one name in each area, and discards a refused write" do
            a = adapters()
            s = a.d.scope
            assert a.d.skills.system(s) == nil

            system = skill("net", area: "_network", name: "network", kind: :system)

            write(a, fn tx ->
              :ok = a.d.skills.save(tx, skill("s1", name: "facades"))
              :ok = a.d.skills.save(tx, system)
              :ok = a.d.skills.save(tx, %{system | level: :required})
            end)

            assert %{id: "net", kind: :system, level: :required} = a.d.skills.system(s)

            error =
              assert_raise DomainError, fn ->
                write(a, fn tx ->
                  :ok = a.d.skills.save(tx, skill("s2"))
                  :ok = a.d.skills.save(tx, %{system | id: "other", name: "other"})
                end)
              end

            assert error.code == :system_skill_exists

            assert_refused(a, "skills_area_name", fn tx ->
              :ok = a.d.skills.save(tx, skill("s3"))
              :ok = a.d.skills.save(tx, skill("s4", name: "facades"))
            end)

            assert a.d.skills.list(s, %{}) |> ids() == ~w(s1 net)
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "SkillStore versions" do
          test "CT5 gives back the version it was given, whole, and nil for one it does not hold" do
            a = adapters()

            rich =
              skill_version("v1",
                notes: "first",
                channel: :beta,
                state: :retired,
                decided_by: "luis",
                decided_at: day(2),
                reason: "ok",
                retired_by: "luis",
                retired_at: day(4),
                deadline: day(9),
                compatibility: %{agents: ["claude"], requires: ["git"]},
                history: [%{at: day(1), by: "marta", kind: :published}]
              )

            write(a, &(:ok = a.d.skills.save_version(&1, rich)))

            assert same_instants(a.d.skills.get_version(a.d.scope, "v1")) == same_instants(rich)
            assert a.d.skills.get_version(a.d.scope, "nope") == nil
          end

          test "CT5 lists the versions in publication order, of a skill, by area and by state" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok = a.d.skills.save_version(tx, skill_version("v3"))

              :ok =
                a.d.skills.save_version(
                  tx,
                  skill_version("v1", skill_id: "s2", area: "projects", state: :approved)
                )

              :ok = a.d.skills.save_version(tx, skill_version("v4", state: :rejected))
              :ok = a.d.skills.save_version(tx, skill_version("v2", area: "building"))
            end)

            write(a, &(:ok = a.d.skills.save_version(&1, skill_version("v3", state: :approved))))

            assert a.d.skills.versions(s, "s1") |> ids() == ~w(v3 v4 v2)
            assert a.d.skills.versions(s, "s2") |> ids() == ~w(v1)
            assert a.d.skills.versions(s, "nope") == []
            assert a.d.skills.get_version(s, "v3").state == :approved

            list = &(a.d.skills.list_versions(s, &1) |> ids())
            assert list.(%{}) == ~w(v3 v1 v4 v2)
            assert list.(%{areas: nil, states: nil}) == ~w(v3 v1 v4 v2)
            assert list.(%{areas: ["regulations", "building"]}) == ~w(v3 v4 v2)
            assert list.(%{states: [:approved, :rejected]}) == ~w(v3 v1 v4)
            assert list.(%{areas: ["regulations"], states: [:approved]}) == ~w(v3)
            assert list.(%{areas: []}) == []
            assert list.(%{states: []}) == []
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "SkillStore agents" do
          test "CT5 keeps what each agent carries, one record for each skill and agent" do
            a = adapters()
            s = a.d.scope

            rich =
              skill_install("i4",
                version: "1.0.0",
                version_id: "v1",
                sha256: "abc",
                reported_at: day(3),
                channel: :beta,
                history: [%{at: day(3), by: "ana", kind: :installed}]
              )

            write(a, fn tx ->
              :ok = a.d.skills.save_install(tx, rich)
              :ok = a.d.skills.save_install(tx, skill_install("i2", actor: "luis"))
              :ok = a.d.skills.save_install(tx, skill_install("i1", skill_id: "s2"))
              :ok = a.d.skills.save_install(tx, skill_install("i3", key_id: "k-2"))
            end)

            assert same_instants(a.d.skills.get_install(s, "s1", "ana", "k-1")) ==
                     same_instants(rich)

            assert a.d.skills.get_install(s, "s2", "luis", "k-1") == nil
            assert a.d.skills.installs(s, "s1") |> ids() == ~w(i4 i2 i3)
            assert a.d.skills.installs_of(s, "ana", "k-1") |> ids() == ~w(i4 i1)
            assert a.d.skills.installs(s, "nope") == []
            assert a.d.skills.installs_of(s, "ana", "nope") == []

            write(a, &(:ok = a.d.skills.save_install(&1, %{rich | version: "2.0.0"})))
            assert a.d.skills.get_install(s, "s1", "ana", "k-1").version == "2.0.0"
            assert a.d.skills.installs(s, "s1") |> ids() == ~w(i4 i2 i3)

            assert_refused(
              a,
              "skill_installs_agent",
              &(:ok = a.d.skills.save_install(&1, skill_install("i5")))
            )

            assert a.d.skills.installs(s, "s1") |> ids() == ~w(i4 i2 i3)
          end

          test "CT5 keeps one refusal for each skill and agent, and removes it" do
            a = adapters()
            s = a.d.scope
            assert a.d.skills.get_refusal(s, "s1", "ana", "k-1") == nil

            write(a, fn tx ->
              :ok = a.d.skills.save_refusal(tx, refusal())
              :ok = a.d.skills.save_refusal(tx, refusal(key_id: "k-2"))
              :ok = a.d.skills.save_refusal(tx, refusal(core: 2, at: day(4)))
            end)

            assert same_instants(a.d.skills.get_refusal(s, "s1", "ana", "k-1")) ==
                     same_instants(refusal(core: 2, at: day(4)))

            write(a, fn tx ->
              :ok = a.d.skills.delete_refusal(tx, "s1", "ana", "k-1")
              :ok = a.d.skills.delete_refusal(tx, "s1", "nobody", "k-1")
            end)

            assert a.d.skills.get_refusal(s, "s1", "ana", "k-1") == nil
            assert %{core: 1} = a.d.skills.get_refusal(s, "s1", "ana", "k-2")
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "SkillStore transactions and networks" do
          test "CT5 reads inside a transaction what it wrote, and discards all of it when it fails" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok = a.d.skills.save(tx, skill("s1"))
              :ok = a.d.skills.save_refusal(tx, refusal())
            end)

            assert_raise RuntimeError, "boom", fn ->
              write(a, fn tx ->
                :ok = a.d.skills.save(tx, skill("s1", level: :required))
                :ok = a.d.skills.save(tx, skill("net", kind: :system))
                :ok = a.d.skills.save_version(tx, skill_version("v1"))
                :ok = a.d.skills.save_install(tx, skill_install("i1"))
                :ok = a.d.skills.delete_refusal(tx, "s1", "ana", "k-1")
                :ok = a.d.skills.save_refusal(tx, refusal(actor: "luis"))

                assert a.d.skills.get(tx, "s1").level == :required
                assert a.d.skills.find(tx, "regulations", "name-s1").id == "s1"
                assert a.d.skills.system(tx).id == "net"
                assert a.d.skills.list(tx, %{}) |> ids() == ~w(s1 net)
                assert a.d.skills.get_version(tx, "v1").id == "v1"
                assert a.d.skills.versions(tx, "s1") |> ids() == ~w(v1)
                assert a.d.skills.list_versions(tx, %{}) |> ids() == ~w(v1)
                assert a.d.skills.get_install(tx, "s1", "ana", "k-1").id == "i1"
                assert a.d.skills.installs(tx, "s1") |> ids() == ~w(i1)
                assert a.d.skills.installs_of(tx, "ana", "k-1") |> ids() == ~w(i1)
                assert a.d.skills.get_refusal(tx, "s1", "ana", "k-1") == nil
                assert %{core: 1} = a.d.skills.get_refusal(tx, "s1", "luis", "k-1")
                raise "boom"
              end)
            end

            assert a.d.skills.get(s, "s1").level == :optional
            assert a.d.skills.system(s) == nil
            assert a.d.skills.list(s, %{}) |> ids() == ~w(s1)
            assert a.d.skills.list_versions(s, %{}) == []
            assert a.d.skills.installs(s, "s1") == []
            assert %{core: 1} = a.d.skills.get_refusal(s, "s1", "ana", "k-1")
            assert a.d.skills.get_refusal(s, "s1", "luis", "k-1") == nil
          end

          test "CT5 keeps the skills of each network apart" do
            a = adapters()
            s = a.d.scope
            other = other_scope(a)
            system = skill("net", name: "network", kind: :system)

            write(a, fn tx ->
              :ok = a.d.skills.save(tx, skill("s1"))
              :ok = a.d.skills.save(tx, system)
              :ok = a.d.skills.save_version(tx, skill_version("v1"))
              :ok = a.d.skills.save_install(tx, skill_install("i1"))
              :ok = a.d.skills.save_refusal(tx, refusal())
            end)

            assert a.d.skills.get(other, "s1") == nil
            assert a.d.skills.find(other, "regulations", "name-s1") == nil
            assert a.d.skills.system(other) == nil
            assert a.d.skills.list(other, %{}) == []
            assert a.d.skills.get_version(other, "v1") == nil
            assert a.d.skills.versions(other, "s1") == []
            assert a.d.skills.list_versions(other, %{}) == []
            assert a.d.skills.get_install(other, "s1", "ana", "k-1") == nil
            assert a.d.skills.installs(other, "s1") == []
            assert a.d.skills.installs_of(other, "ana", "k-1") == []
            assert a.d.skills.get_refusal(other, "s1", "ana", "k-1") == nil

            tx = Tejente.Knowledge.Shared.Domain.Tx.new(other, ["regulations"])
            :ok = a.d.skills.save(tx, system)
            :ok = a.d.skills.save(tx, skill("s1", level: :required))
            :ok = a.d.skills.save_install(tx, skill_install("i1"))
            :ok = a.d.skills.delete_refusal(tx, "s1", "ana", "k-1")

            assert a.d.skills.get(s, "s1").level == :optional
            assert a.d.skills.system(other).id == "net"
            assert %{core: 1} = a.d.skills.get_refusal(s, "s1", "ana", "k-1")
          end
        end
      end
    ]
  end
end
