defmodule Tejente.Knowledge.SkillStoreTest do
  @moduledoc "SK1, SK2, SK6 (plan 2026-12-17-skill-library): skills in PostgreSQL, whole, one network apart from another."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork, as: Uow
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Skills.Application.EnsureSystemSkill
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillInstall, SkillVersion}
  alias Tejente.Knowledge.Skills.Infrastructure.EctoSkillStore, as: Store
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    :ok
  end

  @at ~U[2026-12-17 10:00:00Z]

  defp skill(id, area, name, extra \\ %{}) do
    {:ok, s} =
      Skill.create(Map.merge(%{id: id, area: area, name: name, by: "ana", at: @at}, extra))

    s
  end

  defp version(id, skill_id, area, number) do
    {:ok, v} =
      SkillVersion.publish(%{
        id: id,
        skill_id: skill_id,
        area: area,
        version: number,
        notes: "Notas",
        package: %{
          document_id: "document_1",
          document_version: 1,
          name: "p.zip",
          media_type: "application/zip",
          size: 3,
          sha256: "sha256:" <> String.duplicate("b", 64)
        },
        by: "ana",
        at: @at
      })

    v
  end

  test "SK1 a skill comes back whole, with its level and audience; get finds it by id and by area and name" do
    acme = Scope.new("acme")

    s =
      skill("skill_1", "projects", "review-plans", %{
        level: :required,
        audience: %{roles: ["role:partner"], people: ["pedro"]}
      })

    Uow.in_area(acme, "projects", &Store.save(&1, s))

    assert ^s = Store.get(acme, "skill_1")
    assert ^s = Store.find(acme, "projects", "review-plans")
    assert Store.get(acme, "skill_missing") == nil
    assert Store.find(acme, "regulations", "review-plans") == nil
  end

  test "SK1 a name is unique in its area, and free in another" do
    acme = Scope.new("acme")
    Uow.in_area(acme, "projects", &Store.save(&1, skill("skill_1", "projects", "review-plans")))

    Uow.in_area(
      acme,
      "regulations",
      &Store.save(&1, skill("skill_2", "regulations", "review-plans"))
    )

    assert_raise Postgrex.Error, fn ->
      Uow.in_area(acme, "projects", &Store.save(&1, skill("skill_3", "projects", "review-plans")))
    end

    assert ["skill_1", "skill_2"] = acme |> Store.list(%{}) |> Enum.map(& &1.id)
    assert ["skill_2"] = acme |> Store.list(%{areas: ["regulations"]}) |> Enum.map(& &1.id)
  end

  test "SK2 a version comes back whole with its history; saving again replaces it" do
    acme = Scope.new("acme")
    v = version("skillv_1", "skill_1", "projects", "1.0.0")
    Uow.in_area(acme, "projects", &Store.save_version(&1, v))
    assert ^v = Store.get_version(acme, "skillv_1")

    {:ok, approved} = SkillVersion.approve(v, "marta", ~U[2026-12-17 11:00:00Z])
    Uow.in_area(acme, "projects", &Store.save_version(&1, approved))
    assert ^approved = Store.get_version(acme, "skillv_1")
    assert Store.get_version(acme, "skillv_missing") == nil
  end

  test "SK2 versions are listed by skill in publication order, and by area and state" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save_version(tx, version("skillv_1", "skill_1", "projects", "1.0.0"))
      Store.save_version(tx, version("skillv_2", "skill_1", "projects", "1.1.0"))
      Store.save_version(tx, version("skillv_3", "skill_2", "regulations", "1.0.0"))
    end)

    {:ok, approved} =
      SkillVersion.approve(version("skillv_2", "skill_1", "projects", "1.1.0"), "m", @at)

    Uow.in_area(acme, "projects", &Store.save_version(&1, approved))

    assert ["skillv_1", "skillv_2"] = acme |> Store.versions("skill_1") |> Enum.map(& &1.id)

    assert ["skillv_1", "skillv_3"] =
             acme |> Store.list_versions(%{states: [:pending]}) |> Enum.map(& &1.id)

    assert ["skillv_1"] =
             acme
             |> Store.list_versions(%{areas: ["projects"], states: [:pending]})
             |> Enum.map(& &1.id)

    assert [] = Store.list_versions(acme, %{areas: []})
  end

  test "SK1 another network never sees them" do
    Uow.in_area(Scope.new("acme"), "projects", fn tx ->
      Store.save(tx, skill("skill_1", "projects", "review-plans"))
      Store.save_version(tx, version("skillv_1", "skill_1", "projects", "1.0.0"))
    end)

    globex = Scope.new("globex")
    assert Store.get(globex, "skill_1") == nil
    assert Store.find(globex, "projects", "review-plans") == nil
    assert Store.get_version(globex, "skillv_1") == nil
    assert Store.list(globex, %{}) == []
    assert Store.list_versions(globex, %{}) == []
  end

  defp system_skill(id, name) do
    {:ok, s} = Skill.system(%{id: id, name: name, by: "system", at: @at})
    s
  end

  test "SS2 a network keeps one system skill: a second is refused, saving the same again is not" do
    acme = Scope.new("acme")
    first = system_skill("skill_1", "acme-net")
    Uow.in_area(acme, first.area, &Store.save(&1, first))
    Uow.in_area(acme, first.area, &Store.save(&1, first))

    assert_raise Tejente.Knowledge.Shared.Domain.DomainError, ~r/already has/, fn ->
      Uow.in_area(acme, first.area, &Store.save(&1, system_skill("skill_2", "other-net")))
    end

    assert ^first = Store.system(acme)
    assert ["skill_1"] = acme |> Store.list(%{}) |> Enum.map(& &1.id)
  end

  test "SS5 another network never sees the system skill, and each has its own" do
    acme = Scope.new("acme")
    globex = Scope.new("globex")
    s = system_skill("skill_1", "acme-net")
    Uow.in_area(acme, s.area, &Store.save(&1, s))

    {:ok, v} =
      SkillVersion.system_version(%{
        id: "skillv_1",
        skill_id: s.id,
        version: "1.0.0",
        notes: "Core",
        text: "# Acme",
        by: "system",
        at: @at
      })

    Uow.in_area(acme, s.area, &Store.save_version(&1, v))

    assert ^v = Store.get_version(acme, "skillv_1")
    assert Store.system(globex) == nil
    assert Store.get(globex, "skill_1") == nil
    assert Store.versions(globex, "skill_1") == []

    Uow.in_area(globex, s.area, &Store.save(&1, system_skill("skill_1", "globex-net")))
    assert %{name: "globex-net"} = Store.system(globex)
  end

  test "SS18 a refusal comes back whole, one per agent, and no other network sees it" do
    acme = Scope.new("acme")
    at = ~U[2026-12-20 10:00:00.000000Z]
    refusal = %{skill_id: "skill_1", actor: "ana", key_id: "key_1", core: 1, at: at}

    for core <- [1, 2],
        do: Uow.in_area(acme, "_network", &Store.save_refusal(&1, %{refusal | core: core}))

    assert Store.get_refusal(acme, "skill_1", "ana", "key_1") == %{refusal | core: 2}
    assert Store.get_refusal(acme, "skill_1", "ana", "key_2") == nil
    assert Store.get_refusal(Scope.new("globex"), "skill_1", "ana", "key_1") == nil
  end

  test "SS20 removing a refusal takes only that agent's, of that network" do
    acme = Scope.new("acme")
    at = ~U[2026-12-20 10:00:00.000000Z]
    refusal = %{skill_id: "skill_1", actor: "ana", key_id: "key_1", core: 1, at: at}
    other = %{refusal | key_id: "key_2"}

    for r <- [refusal, other],
        do: Uow.in_area(acme, "_network", &Store.save_refusal(&1, r))

    Uow.in_area(
      Scope.new("globex"),
      "_network",
      &Store.delete_refusal(&1, "skill_1", "ana", "key_1")
    )

    assert Store.get_refusal(acme, "skill_1", "ana", "key_1") == refusal

    Uow.in_area(acme, "_network", &Store.delete_refusal(&1, "skill_1", "ana", "key_1"))
    assert Store.get_refusal(acme, "skill_1", "ana", "key_1") == nil
    assert Store.get_refusal(acme, "skill_1", "ana", "key_2") == other
  end

  defp stored_fields(network, id) do
    %{rows: [[data]]} =
      Repo.query!("SELECT data FROM knowledge.skills WHERE network_id = $1 AND id = $2", [
        network,
        id
      ])

    data["f"]
  end

  test "SS5 the data of an area skill has no kind, so the previous release still reads it" do
    acme = Scope.new("acme")
    s = skill("skill_1", "projects", "review-plans")
    Uow.in_area(acme, s.area, &Store.save(&1, s))

    refute Map.has_key?(stored_fields("acme", "skill_1"), "kind")
    assert ^s = Store.get(acme, "skill_1")
  end

  defp install(id, skill_id, actor, key_id),
    do:
      SkillInstall.new(%{
        id: id,
        skill_id: skill_id,
        area: "projects",
        actor: actor,
        key_id: key_id,
        key_name: "agent #{key_id}",
        at: @at
      })

  test "SK14 what an agent carries comes back whole; an agent is the member plus the key" do
    acme = Scope.new("acme")
    a = install("inst_1", "skill_1", "pedro", "key_a")
    b = install("inst_2", "skill_1", "pedro", "key_b")
    other = install("inst_3", "skill_2", "pedro", "key_a")

    {:ok, v, _} =
      SkillInstall.report(
        a,
        elem(
          SkillVersion.approve(version("skillv_1", "skill_1", "projects", "1.0.0"), "m", @at),
          1
        ),
        :beta,
        @at
      )

    Uow.in_area(acme, "projects", fn tx ->
      Store.save_install(tx, v)
      Store.save_install(tx, b)
      Store.save_install(tx, other)
    end)

    assert ^v = Store.get_install(acme, "skill_1", "pedro", "key_a")
    assert %{key_id: "key_b"} = Store.get_install(acme, "skill_1", "pedro", "key_b")
    assert Store.get_install(acme, "skill_1", "pedro", "key_c") == nil
    assert ["inst_1", "inst_2"] = acme |> Store.installs("skill_1") |> Enum.map(& &1.id)

    # saving again replaces it
    Uow.in_area(
      acme,
      "projects",
      &Store.save_install(
        &1,
        SkillInstall.report_trial(v, version("skillv_9", "skill_1", "projects", "9.0.0"), @at)
      )
    )

    assert %{trial_version: "9.0.0", version: "1.0.0"} =
             Store.get_install(acme, "skill_1", "pedro", "key_a")

    # one record per agent and skill, and another network sees none
    assert_raise Postgrex.Error, fn ->
      Uow.in_area(
        acme,
        "projects",
        &Store.save_install(&1, install("inst_9", "skill_1", "pedro", "key_a"))
      )
    end

    assert [] = Store.installs(Scope.new("globex"), "skill_1")
    assert Store.get_install(Scope.new("globex"), "skill_1", "pedro", "key_a") == nil
  end

  test "SK26 SK27 SK28 an archived skill, a deadline, a compatibility and a declared agent come back whole" do
    acme = Scope.new("acme")

    {:ok, archived} =
      Skill.archive(skill("skill_1", "projects", "review-plans"), "marta", @at, "old")

    {:ok, v} =
      SkillVersion.publish(%{
        id: "skillv_1",
        skill_id: "skill_1",
        area: "projects",
        version: "1.0.0",
        notes: nil,
        compatibility: %{agents: ["claude-code"], requires: ["python3"]},
        package: %{
          document_id: "document_1",
          document_version: 1,
          name: "p.zip",
          media_type: "application/zip",
          size: 3,
          sha256: "sha256:" <> String.duplicate("b", 64)
        },
        by: "ana",
        at: @at
      })

    {:ok, v} = SkillVersion.approve(v, "marta", @at, :stable, ~D[2027-01-10])

    {:ok, profile} =
      Tejente.Knowledge.Skills.Domain.AgentProfile.parse(%{kind: "claude-code", has: ["bash"]})

    declared = "inst_1" |> install("skill_1", "pedro", "key_a") |> SkillInstall.declare(profile)

    Uow.in_area(acme, "projects", fn tx ->
      Store.save(tx, archived)
      Store.save_version(tx, v)
      Store.save_install(tx, declared)
    end)

    assert ^archived = Store.get(acme, "skill_1")
    assert Skill.archived?(Store.get(acme, "skill_1"))

    assert %{deadline: ~D[2027-01-10], compatibility: %{requires: ["python3"]}} =
             Store.get_version(acme, "skillv_1")

    assert %{profile: %{kind: "claude-code", has: ["bash"]}} =
             Store.get_install(acme, "skill_1", "pedro", "key_a")
  end

  test "SK28 an install stored without the profile key comes back as an agent with nothing" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save_install(tx, install("inst_1", "skill_1", "pedro", "key_a"))
    end)

    Repo.query!(
      "UPDATE knowledge.skill_installs SET data = jsonb_set(data, '{f}', (data->'f') - 'profile')"
    )

    assert %{rows: [[false]]} =
             Repo.query!("SELECT data->'f' ? 'profile' FROM knowledge.skill_installs")

    stored = Store.get_install(acme, "skill_1", "pedro", "key_a")
    assert %{kind: nil, has: []} = SkillInstall.profile_of(stored)
  end

  test "SK26 SK27 SK28 what was stored before these fields existed comes back with their defaults" do
    acme = Scope.new("acme")

    Uow.in_area(acme, "projects", fn tx ->
      Store.save(tx, skill("skill_1", "projects", "review-plans"))
      Store.save_version(tx, version("skillv_1", "skill_1", "projects", "1.0.0"))
    end)

    # rows written by the previous release carried none of the new keys in their object
    strip = fn table, keys ->
      for key <- keys do
        Repo.query!(
          "UPDATE knowledge.#{table} SET data = jsonb_set(data, '{f}', (data->'f') - '#{key}')"
        )
      end
    end

    strip.("skills", ~w(archived_at archived_by archive_reason history))
    strip.("skill_versions", ~w(deadline compatibility))
    strip.("skill_installs", ~w(profile))

    # the keys are really gone from the stored objects
    assert %{rows: [[false]]} =
             Repo.query!("SELECT data->'f' ? 'archived_at' FROM knowledge.skills")

    assert %{rows: [[false]]} =
             Repo.query!("SELECT data->'f' ? 'compatibility' FROM knowledge.skill_versions")

    assert %{archived_at: nil, history: []} = Store.get(acme, "skill_1")

    assert %{deadline: nil, compatibility: %{agents: [], requires: []}} =
             Store.get_version(acme, "skillv_1")
  end

  test "SS7 two nodes booting at once publish one version" do
    w = Postgres.world()

    input = %{
      actor: Tejente.Shared.Actor.system(),
      network_name: "Acme",
      network_url: "https://tejente.example/n/acme",
      description: nil
    }

    results =
      1..4
      |> Task.async_stream(fn _ -> EnsureSystemSkill.run(w.d, input) end, max_concurrency: 4)
      |> Enum.map(fn {:ok, {:ok, result}} -> result.published end)

    assert Enum.sort(results) == [false, false, false, true]
    skill = Store.system(w.d.scope)
    assert [%{version: "1.0.0", state: :approved}] = Store.versions(w.d.scope, skill.id)
  end
end
