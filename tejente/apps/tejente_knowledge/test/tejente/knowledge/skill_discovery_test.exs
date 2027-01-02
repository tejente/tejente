defmodule Tejente.Knowledge.SkillDiscoveryTest do
  @moduledoc "SS19–SS21 (SPRINT-068, ADR-086): an agent learns that the network skill is missing or old."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Pending.Application.Pending
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Knowledge.Skills.Application.{Archive, DiscoverSetup, EnsureSystemSkill, Report}
  alias Tejente.Knowledge.Skills.Application.{Retire, Setup, SetupUpdate}
  alias Tejente.Knowledge.Skills.Domain.{NetworkSkill, Skill, SkillVersion}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}
  alias Tejente.Shared.Actor

  @network %{
    network_name: "Acme",
    network_url: "https://tejente.example/n/acme",
    description: nil
  }

  defp actors do
    Fixture.actors() ++
      [
        %{id: "agent:guest", kind: :agent, roles: []},
        %{id: "boss", kind: :person, roles: [], admin: true}
      ]
  end

  defp world(ensure? \\ true) do
    w = Fixture.setup(actors: actors())
    if ensure?, do: {:ok, _} = ensure(w)
    w
  end

  defp ensure(w), do: EnsureSystemSkill.run(w.d, Map.put(@network, :actor, Actor.system()))
  defp opts(key \\ "key_1"), do: %{key: "claude-code", key_id: key}
  defp skill(w), do: w.d.skills.system(w.d.scope)
  defp versions(w), do: w.d.skills.versions(w.d.scope, skill(w).id)
  defp offered(w), do: SkillVersion.latest_approved(versions(w))

  defp discover(w, extra \\ %{}, key \\ "key_1") do
    {:ok, found} = DiscoverSetup.run(w.d, "agent:guest", Map.merge(opts(key), extra))
    found
  end

  defp report(w, extra \\ %{}, key \\ "key_1") do
    v = offered(w)
    cmd = Map.merge(%{name: skill(w).name, version: v.version, sha256: v.package.sha256}, extra)
    {:ok, result} = Report.run(w.d, "agent:guest", cmd, opts(key))
    result
  end

  defp rules(w, text) do
    cmd = %{request_id: Fixture.req(), house_rules: text, confirm: true}
    {:ok, result} = SetupUpdate.run(w.d, "boss", cmd, Map.merge(opts("boss_key"), @network))
    result
  end

  defp decline(w),
    do: {:ok, _} = Setup.run(w.d, "agent:guest", %{declined: true}, opts())

  # a network whose skill was born with core 6, as its release left it
  defp world_on_core_6 do
    w = world(false)

    {:ok, s} =
      Skill.system(%{id: "skill_sys", name: "acme-net", by: "system", at: DateTime.utc_now()})

    w.d.uow.in_area(w.d.scope, s.area, &w.d.skills.save(&1, s))
    publish_core(w, 6, "1.0.0")
    w
  end

  # a core as its release would have published it
  defp publish_core(w, core, version) do
    {:ok, v} =
      SkillVersion.system_version(%{
        id: "skillv_core_#{core}",
        skill_id: skill(w).id,
        version: version,
        notes: "Core #{core}",
        text: "core #{core}",
        core: core,
        house_rules: "",
        by: "system",
        at: DateTime.utc_now()
      })

    w.d.uow.in_area(w.d.scope, skill(w).area, &w.d.skills.save_version(&1, v))
  end

  test "SS19 an agent without the skill gets the instruction, and none after it reports" do
    w = world()
    name = skill(w).name

    assert %{name: ^name, latest_version: "1.0.0", instruction: instruction} = found = discover(w)
    refute Map.has_key?(found, :carried_version)
    assert instruction =~ "Ask your person"
    assert instruction =~ "skill setup"
    assert instruction =~ "declined: true"

    report(w)

    assert discover(w) == %{name: name, latest_version: "1.0.0", carried_version: "1.0.0"}
    assert %{instruction: _} = discover(w, %{}, "key_2")
  end

  test "SS19 an older or a retired version carried brings the instruction" do
    w = world()
    report(w)
    rules(w, "- Ask before you delete.")

    assert %{latest_version: "1.0.1", carried_version: "1.0.0", instruction: text} = discover(w)
    assert text =~ "1.0.0"

    report(w)

    {:ok, _} =
      Retire.run(
        w.d,
        "boss",
        %{request_id: Fixture.req(), id: skill(w).id, version: "1.0.1", reason: "bad"},
        opts("boss_key")
      )

    assert %{latest_version: "1.0.0", carried_version: "1.0.1", instruction: _} = discover(w)
  end

  test "SS19 nothing is said of a network with no skill or with it archived" do
    assert discover(world(false)) == nil

    w = world()
    {:ok, _} = Archive.run(w.d, "boss", %{request_id: Fixture.req(), id: skill(w).id}, opts())
    assert discover(w) == nil
  end

  test "SS20 after a no it stays silent through house rules and speaks again for an important core" do
    w = world()
    decline(w)
    assert discover(w) == nil

    rules(w, "- One.")
    rules(w, "- Two.")
    assert discover(w) == nil
    # the refusal is of that agent only
    assert %{instruction: _} = discover(w, %{}, "key_2")

    next = NetworkSkill.core() + 1
    publish_core(w, next, "1.1.0")
    assert discover(w, %{important?: fn _ -> false end}) == nil

    assert %{latest_version: "1.1.0", instruction: _} =
             discover(w, %{important?: &(&1 == next)})

    # declining that core silences it again
    decline(w)
    assert discover(w, %{important?: &(&1 == next)}) == nil
  end

  test "SS20 an important core between the refused and the offered one reopens it" do
    w = world()
    decline(w)
    next = NetworkSkill.core() + 1
    publish_core(w, next + 1, "1.2.0")

    assert %{instruction: _} = discover(w, %{important?: &(&1 == next)})
    assert discover(w, %{important?: &(&1 == NetworkSkill.core())}) == nil
  end

  test "SS20 a later report removes the refusal of that key; setup and a trial do not" do
    w = world()
    report(w)
    decline(w)
    rules(w, "- New.")

    {:ok, _} = Setup.run(w.d, "agent:guest", %{}, opts())
    report(w, %{trial: true})
    assert discover(w) == nil

    # repeating what it already carried is a successful report too
    v1 = Enum.find(versions(w), &(&1.version == "1.0.0"))
    report(w, %{version: "1.0.0", sha256: v1.package.sha256})

    assert %{carried_version: "1.0.0", latest_version: "1.0.1", instruction: _} = discover(w)
    assert OMap.values(Env.db(w.d.scope).skill_refusals) == []
  end

  test "SS27 who declined core 6 is offered the skill again by this release" do
    w = world_on_core_6()
    decline(w)
    assert discover(w) == nil

    assert {:ok, %{published: true, version: "1.1.0"}} = ensure(w)
    assert %{latest_version: "1.1.0", instruction: text} = discover(w)
    assert text =~ "Ask your person"

    # a no to this core silences it again
    decline(w)
    assert discover(w) == nil
  end

  @all Enum.uniq(["knowledge.skill.read", "knowledge.pending.read"] ++ Permissions.permissions())

  defp listed(w, key \\ "key_1", cmd \\ %{}) do
    opts = %{key: "claude-code", key_id: key, permissions: @all}
    {:ok, %{groups: groups}} = Pending.run(w.d, "agent:guest", cmd, opts)
    Enum.flat_map(groups, & &1.items)
  end

  test "SS21 an agent on v1 sees the delay in pending, with no handoff sent" do
    w = world()
    report(w)
    assert listed(w) == []

    rules(w, "- Ask before you delete.")

    id = skill(w).id
    assert [%{type: :skill_update, id: ^id, summary: summary} = item] = listed(w)
    refute Map.has_key?(item, :area)
    assert summary =~ "1.0.0"
    assert summary =~ "1.0.1"
    assert [_] = listed(w, "key_1", %{types: [:skill_update]})
    assert listed(w, "key_2") == []
    assert OMap.values(Env.db(w.d.scope).handoffs) == []

    # a refusal silences whoami, not the fact
    decline(w)
    assert [_] = listed(w)

    report(w)
    assert listed(w) == []
  end

  test "SS27 who carries the version of core 6 sees this release in pending" do
    w = world_on_core_6()
    report(w)
    assert listed(w) == []

    {:ok, %{version: "1.1.0"}} = ensure(w)
    assert [%{type: :skill_update, summary: summary}] = listed(w)
    assert summary =~ "1.0.0"
    assert summary =~ "1.1.0"
  end

  test "SS21 the delay of the network skill needs knowledge.skill.read" do
    w = world()
    report(w)
    rules(w, "- Ask before you delete.")

    opts = %{key: "claude-code", key_id: "key_1", permissions: ["knowledge.pending.read"]}
    assert {:ok, %{groups: []}} = Pending.run(w.d, "agent:guest", %{}, opts)
  end
end
