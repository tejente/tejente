defmodule Tejente.Knowledge.SkillSetupTest do
  @moduledoc "SS12, SS17, SS18 (SPRINT-067, ADR-085): an agent sets up the network skill, or says no."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Skills.Application.{Archive, EnsureSystemSkill, Report, Setup}
  alias Tejente.Knowledge.Skills.Domain.NetworkSkill
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}
  alias Tejente.Shared.Actor

  defp actors do
    Fixture.actors() ++
      [
        %{id: "agent:guest", kind: :agent, roles: []},
        %{id: "boss", kind: :person, roles: [], admin: true}
      ]
  end

  defp world(ensure? \\ true) do
    w = Fixture.setup(actors: actors())

    if ensure? do
      {:ok, _} =
        EnsureSystemSkill.run(w.d, %{
          actor: Actor.system(),
          network_name: "Acme",
          network_url: "https://tejente.example/n/acme",
          description: nil
        })
    end

    w
  end

  defp opts(key \\ "key_1"), do: %{key: "claude-code", key_id: key}
  defp db(w), do: Env.db(w.d.scope)
  defp skill(w), do: w.d.skills.system(w.d.scope)
  defp records(w), do: {OMap.values(db(w).skill_installs), OMap.values(db(w).skill_refusals)}

  test "SS12 an agent that sees no area gets the package with no argument and reports 1.0.0" do
    w = world()

    assert {:ok, result} = Setup.run(w.d, "agent:guest", %{}, opts())
    name = skill(w).name

    assert %{name: ^name, version: "1.0.0", sha256: sha, package: package} = result
    text = Base.decode64!(package.content)
    assert TargetKind.fingerprint(text) == sha
    assert text =~ "name: #{name}\n"
    assert result.verify =~ "sha256"
    assert result.report == %{action: "report", name: name, version: "1.0.0", sha256: sha}
    assert result.suggested_line =~ name

    assert {:ok, %{state: :installed, version: "1.0.0", behind: false}} =
             Report.run(w.d, "agent:guest", Map.delete(result.report, :action), opts())

    assert {[%{delivered_version: "1.0.0"}], []} = records(w)
    assert OMap.values(db(w).documents) == []
  end

  test "SS12 a network without the skill says not found and writes nothing" do
    w = world(false)

    assert {:error, %{code: :not_found}} = Setup.run(w.d, "marta", %{}, opts())
    assert records(w) == {[], []}
  end

  test "SS17 with the skill archived setup does not offer it, nor records a refusal" do
    w = world()

    {:ok, _} =
      Archive.run(w.d, "boss", %{request_id: Fixture.req(), id: skill(w).id}, opts())

    for cmd <- [%{}, %{declined: true}] do
      assert {:error, %{code: :skill_archived}} = Setup.run(w.d, "agent:guest", cmd, opts())
    end

    assert records(w) == {[], []}
  end

  test "SS18 declined is recorded for that agent key only, with no package and no delivery" do
    w = world()

    for _twice <- 1..2 do
      assert {:ok, %{declined: true} = result} =
               Setup.run(w.d, "agent:guest", %{declined: true}, opts())

      refute Map.has_key?(result, :package)
    end

    assert {[], [refusal]} = records(w)
    assert %{actor: "agent:guest", key_id: "key_1"} = refusal
    assert refusal.core == NetworkSkill.core()
    id = skill(w).id
    assert w.d.skills.get_refusal(w.d.scope, id, "agent:guest", "key_1") == refusal
    assert w.d.skills.get_refusal(w.d.scope, id, "agent:guest", "key_2") == nil
    assert w.d.skills.get_refusal(w.d.scope, id, "marta", "key_1") == nil
  end
end
