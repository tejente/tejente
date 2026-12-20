defmodule Tejente.Knowledge.SystemSkillTest do
  @moduledoc "SS1–SS5 (SPRINT-065, ADR-083): the skill of the network, with no area, governed by admins."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Shared.Domain.TargetKind

  alias Tejente.Knowledge.Skills.Application.{
    Archive,
    Follow,
    Get,
    Install,
    List,
    Panel,
    Publish,
    Reactivate,
    Report,
    Retire
  }

  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}

  @name "acme-net"
  @text "# Acme network\n\nAsk before you guess.\n"
  @at ~U[2026-12-20 09:00:00Z]

  # `agent:guest` sees no area at all; `boss` is a network admin and owns no area
  defp actors do
    Fixture.actors() ++
      [
        %{id: "agent:guest", kind: :agent, roles: []},
        %{id: "boss", kind: :person, roles: [], admin: true}
      ]
  end

  defp world(opts \\ []) do
    w = Fixture.setup([actors: actors()] ++ opts)
    Map.put(w, :system, seed(w.d))
  end

  defp seed(d, name \\ @name, versions \\ ["1.0.0"]) do
    {:ok, skill} =
      Skill.system(%{id: d.ids.next(d.scope, "skill"), name: name, by: "system", at: @at})

    d.uow.in_area(d.scope, skill.area, fn tx ->
      :ok = d.skills.save(tx, skill)

      for number <- versions do
        {:ok, v} =
          SkillVersion.system_version(%{
            id: d.ids.next(d.scope, "skillv"),
            skill_id: skill.id,
            version: number,
            notes: "Core",
            text: @text <> number,
            by: "system",
            at: @at
          })

        :ok = d.skills.save_version(tx, v)
      end
    end)

    skill
  end

  defp opts, do: %{key: "claude-code", key_id: "key_1"}
  defp sha(text), do: TargetKind.fingerprint(text)
  defp db(w), do: Env.db(w.d.scope)
  defp count(map), do: length(OMap.values(map))

  defp snapshot(w),
    do:
      Enum.map(
        [db(w).skills, db(w).skill_versions, db(w).documents, db(w).skill_installs],
        &count/1
      )

  defp names({:ok, %{skills: skills}}), do: Enum.map(skills, & &1.name)

  defp publish(w, actor, fields) do
    cmd =
      Map.merge(
        %{
          request_id: req(),
          area: "projects",
          name: "review-plans",
          version: "9.0.0",
          text: "# other",
          confirm: true
        },
        Map.new(fields)
      )

    Publish.run(w.d, actor, cmd, opts())
  end

  defp govern(w, actor, use_case, extra \\ %{}),
    do:
      use_case.run(
        w.d,
        actor,
        Map.merge(%{request_id: req(), id: w.system.id}, extra),
        opts()
      )

  test "SS1 a member who sees no area lists, gets, installs and reports the skill" do
    w = world()
    guest = "agent:guest"

    assert {:ok, %{skills: [listed], total: 1}} = List.run(w.d, guest, %{})
    assert %{name: @name, kind: :system, latest: %{version: "1.0.0"}} = listed
    refute Map.has_key?(listed, :area)
    refute Map.has_key?(listed, :owner)
    refute Map.has_key?(listed, :installs)

    assert {:ok, %{name: @name, kind: :system, versions: [%{version: "1.0.0"}]} = got} =
             Get.run(w.d, guest, %{name: @name})

    refute Map.has_key?(got, :area)
    assert {:ok, %{name: @name}} = Get.run(w.d, guest, %{id: w.system.id})

    assert {:ok, package} = Install.run(w.d, guest, %{name: @name}, opts())
    assert Base.decode64!(package.package.content) == @text <> "1.0.0"
    assert package.sha256 == sha(@text <> "1.0.0")
    assert package.package.name == "SKILL.md"
    refute Map.has_key?(package, :area)

    assert {:ok, %{state: :installed, behind: false}} =
             Report.run(
               w.d,
               guest,
               %{id: w.system.id, version: "1.0.0", sha256: package.sha256},
               opts()
             )

    assert count(db(w).documents) == 0
    assert Enum.all?(db(w).events, &is_nil(&1.area))
  end

  test "SS1 the panel shows it to who sees no area" do
    w = world()

    assert {:ok, %{skills: [row], decides: false}} = Panel.run(w.d, "agent:guest")
    assert %{name: @name, kind: :system, detail: false, latest: %{version: "1.0.0"}} = row
    assert row.area == nil
  end

  test "SS1 it is paged with the area skills and left out of the list of one area" do
    w = world()
    {:ok, r} = publish(w, "marta", %{version: "1.0.0"})

    {:ok, _} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [r.version_id], action: :approve})

    assert {:ok, %{skills: [first], total: 2, next_cursor: cursor}} =
             List.run(w.d, "marta", %{limit: 1})

    assert {:ok, %{skills: [second], total: 2}} =
             List.run(w.d, "marta", %{limit: 1, cursor: cursor})

    assert Enum.sort([first.name, second.name]) == [@name, "review-plans"]
    assert names(List.run(w.d, "marta", %{area: "projects"})) == ["review-plans"]
  end

  test "SS2 a second system skill in the same network is refused" do
    w = world()

    assert_raise Tejente.Knowledge.Shared.Domain.DomainError, ~r/already has/, fn ->
      seed(w.d, "another-net")
    end

    assert names(List.run(w.d, "boss", %{})) == [@name]
  end

  test "SS3 nobody but a network admin retires, archives or reactivates it, area owners included" do
    w = world()

    for who <- ["marta", "ana", "luis", "pedro", "agent:guest"] do
      assert {:error, %{code: :forbidden}} =
               govern(w, who, Retire, %{version: "1.0.0", reason: "no"})

      assert {:error, %{code: :forbidden}} = govern(w, who, Archive)
      assert {:error, %{code: :forbidden}} = govern(w, who, Reactivate)
    end

    assert {:ok, %{version: "1.0.0", state: :retired}} =
             govern(w, "boss", Retire, %{version: "1.0.0", reason: "Old core"})

    assert {:ok, %{archived: true} = archived} = govern(w, "boss", Archive)
    refute Map.get(archived, :area)

    for who <- ["marta", "agent:guest"] do
      assert {:error, %{code: :skill_archived}} = Get.run(w.d, who, %{name: @name})
      assert names(List.run(w.d, who, %{archived: true})) == []
    end

    assert names(List.run(w.d, "boss", %{archived: true})) == [@name]
    assert {:ok, %{archived: [%{name: @name}]}} = Panel.run(w.d, "boss")
    assert {:ok, %{archived: []}} = Panel.run(w.d, "marta")

    assert {:ok, %{archived: false}} = govern(w, "boss", Reactivate)
    assert names(List.run(w.d, "agent:guest", %{})) == [@name]
  end

  test "SS3 a network admin retires a version an agent carries: the person is told, the next is offered" do
    w = Fixture.setup(actors: actors())
    w = Map.put(w, :system, seed(w.d, @name, ["1.0.0", "1.1.0"]))

    {:ok, _} =
      Report.run(
        w.d,
        "pedro",
        %{id: w.system.id, version: "1.0.0", sha256: sha(@text <> "1.0.0")},
        opts()
      )

    assert {:ok, result} = govern(w, "boss", Retire, %{version: "1.0.0", reason: "Old core"})

    assert %{state: :retired, carrying: 1, notified: ["pedro"], offered: %{version: "1.1.0"}} =
             result

    assert [%{area: nil}] = Enum.filter(db(w).events, &(&1.type == "SkillVersionRetired"))
  end

  test "SS3 only a network admin sees how many agents carry each version and who" do
    w = world()

    {:ok, _} =
      Report.run(
        w.d,
        "pedro",
        %{id: w.system.id, version: "1.0.0", sha256: sha(@text <> "1.0.0")},
        opts()
      )

    for who <- ["marta", "pedro"] do
      assert {:ok, %{skills: [listed]}} = List.run(w.d, who, %{})
      refute Map.has_key?(listed, :installs)
      assert {:ok, got} = Get.run(w.d, who, %{id: w.system.id})
      refute Map.has_key?(got, :installs)
      assert {:ok, %{skills: [%{detail: false, carriers: []}]}} = Panel.run(w.d, who)
    end

    assert {:ok, %{installs: %{"1.0.0" => 1}}} = Get.run(w.d, "boss", %{id: w.system.id})

    assert {:ok, %{decides: true, skills: [%{detail: true, carriers: [carrier]}]}} =
             Panel.run(w.d, "boss")

    assert %{version: "1.0.0", agents: [%{actor: "pedro"}]} = carrier
  end

  test "SS4 publish naming it is refused in any area and writes nothing" do
    w = world()
    before = snapshot(w)

    for who <- ["boss", "marta", "pedro"] do
      assert {:error, %{code: :system_skill}} = publish(w, who, %{name: @name})
    end

    assert {:error, %{code: :area_not_found}} =
             publish(w, "boss", %{name: @name, area: Skill.network_area()})

    assert snapshot(w) == before
  end

  test "SS5 another network never sees it, and area skills are not followed differently" do
    w = world()
    Env.add_network(w.env, "other", %{areas: [], actors: []})
    other = InMemory.deps(w.env, "other")

    assert other.skills.system(other.scope) == nil
    assert other.skills.get(other.scope, w.system.id) == nil

    assert {:ok, %{notified: []}} = Follow.run(w.d)

    # a name with no area only names the system skill, as before for the rest
    assert {:error, %{code: :invalid_input}} = Get.run(w.d, "pedro", %{name: "review-plans"})
    assert {:error, %{code: :invalid_input}} = Get.run(w.d, "pedro", %{area: "projects"})
  end

  test "SS5 it takes no level and no audience" do
    w = world()

    assert {:error, %{code: :system_skill}} = Skill.define(w.system, %{level: :required})
  end
end
