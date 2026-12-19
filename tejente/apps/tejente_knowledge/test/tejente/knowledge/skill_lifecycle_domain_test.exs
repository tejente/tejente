defmodule Tejente.Knowledge.SkillLifecycleDomainTest do
  @moduledoc """
  SK26–SK30 (plan 2026-12-17-skill-library, section 12): archiving a skill, a deadline per version and the
  compatibility of a version with an agent. Pure: states of the archive, deadlines, who a version is for and
  who counts as behind.
  """
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Skills.Domain.{
    AgentProfile,
    Skill,
    SkillInstall,
    SkillVersion,
    Tracking
  }

  @at ~U[2026-12-17 10:00:00Z]
  @later ~U[2026-12-17 11:00:00Z]

  defp skill(extra \\ %{}) do
    {:ok, skill} =
      Skill.create(
        Map.merge(
          %{id: "skill_1", area: "projects", name: "review-plans", by: "ana", at: @at},
          extra
        )
      )

    skill
  end

  defp version(number, extra \\ %{}) do
    {:ok, v} =
      SkillVersion.publish(
        Map.merge(
          %{
            id: "skillv_#{number}",
            skill_id: "skill_1",
            area: "projects",
            version: number,
            notes: nil,
            package: %{
              document_id: "document_1",
              document_version: 1,
              name: "p.zip",
              media_type: "application/zip",
              size: 10,
              sha256: "sha256:" <> String.pad_leading(number, 64, "0")
            },
            by: "pedro",
            at: @at
          },
          extra
        )
      )

    v
  end

  defp approved(number, extra \\ %{}, deadline \\ nil) do
    {:ok, a} = SkillVersion.approve(version(number, extra), "marta", @later, :stable, deadline)
    a
  end

  defp install(number, versions, profile \\ %{}) do
    base =
      SkillInstall.new(%{
        id: "inst_1",
        skill_id: "skill_1",
        area: "projects",
        actor: "pedro",
        key_id: "key_a",
        key_name: "claude-code",
        at: @at
      })

    {:ok, i, _} =
      SkillInstall.report(base, Enum.find(versions, &(&1.version == number)), :stable, @later)

    {:ok, profile} = AgentProfile.parse(profile)
    SkillInstall.declare(i, profile)
  end

  describe "archive (SK26)" do
    test "SK26 a skill is archived once, with who, when and why, and reactivated once" do
      refute Skill.archived?(skill())

      assert {:ok, %{archived_by: "marta", archived_at: @later} = a} =
               Skill.archive(skill(), "marta", @later, " replaced by plan-review ")

      assert Skill.archived?(a)
      assert a.archive_reason == "replaced by plan-review"
      assert [:archived] = Enum.map(a.history, & &1.kind)

      assert {:error, %{code: :invalid_transition}} = Skill.archive(a, "marta", @later, nil)

      assert {:ok, r} = Skill.reactivate(a, "marta", @later)
      refute Skill.archived?(r)
      assert r.archived_at == nil
      assert [:archived, :reactivated] = Enum.map(r.history, & &1.kind)

      assert {:error, %{code: :invalid_transition}} = Skill.reactivate(r, "marta", @later)
    end

    test "SK26 archiving keeps everything else of the skill" do
      {:ok, a} = Skill.archive(skill(%{level: :required}), "marta", @later, nil)
      assert %{level: :required, name: "review-plans", area: "projects"} = a
    end
  end

  describe "deadline (SK27)" do
    test "SK27 only a required skill takes a deadline, and it cannot be in the past" do
      today = ~D[2026-12-17]

      assert {:ok, ~D[2027-01-10]} = SkillVersion.deadline("2027-01-10", :required, today)
      assert {:ok, ~D[2026-12-17]} = SkillVersion.deadline("2026-12-17", :required, today)
      assert {:ok, nil} = SkillVersion.deadline(nil, :optional, today)
      assert {:ok, nil} = SkillVersion.deadline(nil, :required, today)

      for level <- [:optional, :recommended] do
        assert {:error, %{code: :deadline_not_allowed}} =
                 SkillVersion.deadline("2027-01-10", level, today)
      end

      assert {:error, %{code: :invalid_deadline}} =
               SkillVersion.deadline("2026-12-16", :required, today)

      assert {:error, %{code: :invalid_deadline}} =
               SkillVersion.deadline("next friday", :required, today)

      assert {:error, %{code: :invalid_deadline}} =
               SkillVersion.deadline(20_270_110, :required, today)
    end

    test "SK27 an approved version keeps the deadline the owner set" do
      assert %{deadline: ~D[2027-01-10]} = approved("2.0.0", %{}, ~D[2027-01-10])
      assert %{deadline: nil} = approved("2.0.0")
    end

    test "SK27 the deadline of a version is overdue the day after it" do
      v = approved("2.0.0", %{}, ~D[2027-01-10])
      refute SkillVersion.overdue?(v, ~D[2027-01-10])
      assert SkillVersion.overdue?(v, ~D[2027-01-11])
      refute SkillVersion.overdue?(approved("2.0.0"), ~D[2030-01-01])
    end
  end

  describe "compatibility (SK28)" do
    test "SK28 a version declares which agents it is for and what it needs" do
      assert {:ok, %{agents: ["claude-code"], requires: ["bash", "python3"]}} =
               SkillVersion.compatibility(%{
                 agents: ["claude-code"],
                 requires: ["bash", "python3"]
               })

      assert {:ok, %{agents: [], requires: []}} = SkillVersion.compatibility(nil)

      assert {:error, %{code: :invalid_input}} = SkillVersion.compatibility(%{agents: "all"})
      assert {:error, %{code: :invalid_input}} = SkillVersion.compatibility(%{requires: [""]})
      assert {:error, %{code: :invalid_input}} = SkillVersion.compatibility(%{requires: [1]})
    end

    test "SK28 a version with no declaration is for every agent" do
      {:ok, any} = AgentProfile.parse(nil)
      assert SkillVersion.compatible?(version("1.0.0"), any)
    end

    test "SK28 an agent must be of a kind the version names and have what it needs" do
      v = version("1.0.0", %{compatibility: %{agents: ["claude-code"], requires: ["python3"]}})
      {:ok, ok} = AgentProfile.parse(%{kind: "claude-code", has: ["python3", "bash"]})
      {:ok, wrong_kind} = AgentProfile.parse(%{kind: "muse", has: ["python3"]})
      {:ok, lacks} = AgentProfile.parse(%{kind: "claude-code", has: ["bash"]})
      {:ok, nothing} = AgentProfile.parse(nil)

      assert SkillVersion.compatible?(v, ok)
      refute SkillVersion.compatible?(v, wrong_kind)
      refute SkillVersion.compatible?(v, lacks)
      refute SkillVersion.compatible?(v, nothing)
    end

    test "SK28 the reason a version does not fit is told" do
      v = version("1.0.0", %{compatibility: %{agents: ["claude-code"], requires: ["python3"]}})
      {:ok, wrong_kind} = AgentProfile.parse(%{kind: "muse", has: []})
      {:ok, lacks} = AgentProfile.parse(%{kind: "claude-code", has: ["bash"]})

      assert SkillVersion.incompatibility(v, wrong_kind) =~ "claude-code"
      assert SkillVersion.incompatibility(v, lacks) =~ "python3"

      assert SkillVersion.incompatibility(
               v,
               elem(AgentProfile.parse(%{kind: "claude-code", has: ["python3"]}), 1)
             ) == nil
    end

    test "SK28 the profile an agent declares is checked" do
      assert {:ok, %{kind: "claude-code", has: ["bash"]}} =
               AgentProfile.parse(%{kind: "claude-code", has: ["bash", "bash"]})

      assert {:error, %{code: :invalid_input}} = AgentProfile.parse(%{kind: 3})
      assert {:error, %{code: :invalid_input}} = AgentProfile.parse(%{has: "bash"})
      assert {:error, %{code: :invalid_input}} = AgentProfile.parse("claude-code")
    end

    test "SK28 the latest offered version is the greatest one the agent can take" do
      v1 = approved("1.0.0")
      v2 = approved("2.0.0", %{compatibility: %{requires: ["python3"]}})
      {:ok, plain} = AgentProfile.parse(%{kind: "muse"})
      {:ok, python} = AgentProfile.parse(%{kind: "muse", has: ["python3"]})

      assert %{version: "1.0.0"} = SkillVersion.latest_approved([v1, v2], :stable, plain)
      assert %{version: "2.0.0"} = SkillVersion.latest_approved([v1, v2], :stable, python)
      assert %{version: "2.0.0"} = SkillVersion.latest_approved([v1, v2], :stable)
    end

    test "SK28 an agent that cannot take the new version is not behind" do
      v1 = approved("1.0.0")
      v2 = approved("2.0.0", %{compatibility: %{requires: ["python3"]}})
      versions = [v1, v2]

      assert :current = Tracking.standing(install("1.0.0", versions, %{kind: "muse"}), versions)

      assert :behind =
               Tracking.standing(
                 install("1.0.0", versions, %{kind: "muse", has: ["python3"]}),
                 versions
               )
    end
  end

  describe "who is behind and by when (SK27)" do
    test "SK27 the report gives each late agent the deadline of what it is offered" do
      s = skill(%{level: :required})
      v1 = approved("1.0.0")
      v2 = approved("2.0.0", %{}, ~D[2027-01-10])
      versions = [v1, v2]

      report =
        Tracking.report(
          s,
          versions,
          [install("1.0.0", versions)],
          [%{id: "pedro", roles: []}, %{id: "ana", roles: []}]
        )

      assert [%{actor: "pedro", offered: "2.0.0", due: ~D[2027-01-10]}] = report.behind
      assert report.missing == ["ana"]
      assert report.deadline == ~D[2027-01-10]
    end

    test "SK27 a skill that is not required shows no deadline" do
      s = skill(%{level: :recommended})
      v2 = approved("2.0.0", %{}, ~D[2027-01-10])
      report = Tracking.report(s, [v2], [], [%{id: "ana", roles: []}])
      assert report.deadline == nil
    end
  end
end
