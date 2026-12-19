defmodule Tejente.Knowledge.SkillTrackingDomainTest do
  @moduledoc """
  SK13–SK19 (plan 2026-12-17-skill-library, section 11): channels, retiring, what each agent carries and who
  is behind. Pure: which version corresponds to each agent and who is late.
  """
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillInstall, SkillVersion, Tracking}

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

  defp version(number, state \\ :approved, channel \\ :stable) do
    {:ok, v} =
      SkillVersion.publish(%{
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
      })

    case state do
      :pending ->
        v

      :rejected ->
        elem(SkillVersion.reject(v, "marta", @later, "no"), 1)

      approved when approved in [:approved, :retired] ->
        {:ok, a} = SkillVersion.approve(v, "marta", @later, channel)
        if state == :retired, do: elem(SkillVersion.retire(a, "marta", @later, "bad"), 1), else: a
    end
  end

  defp install(actor, key, number, channel \\ :stable) do
    base =
      SkillInstall.new(%{
        id: "inst_#{actor}_#{key}",
        skill_id: "skill_1",
        area: "projects",
        actor: actor,
        key_id: key,
        key_name: "agent #{key}",
        at: @at
      })

    {:ok, i, _changed} =
      SkillInstall.report(base, version(number), channel, @later)

    i
  end

  describe "channels (SK13)" do
    test "SK13 approving takes a channel: stable by default, beta when the owner says so" do
      assert %{state: :approved, channel: :stable} = version("1.0.0")
      assert %{state: :approved, channel: :beta} = version("1.0.0", :approved, :beta)

      assert {:error, %{code: :invalid_input}} =
               SkillVersion.approve(version("1.0.0", :pending), "m", @later, :nightly)
    end

    test "SK13 stable offers only stable versions; beta offers the greatest of both" do
      versions = [
        version("1.0.0"),
        version("1.1.0", :approved, :beta),
        version("0.9.0", :rejected),
        version("1.2.0", :pending)
      ]

      assert %{version: "1.0.0"} = SkillVersion.latest_approved(versions, :stable)
      assert %{version: "1.1.0"} = SkillVersion.latest_approved(versions, :beta)
      assert %{version: "1.0.0"} = SkillVersion.latest_approved(versions)
    end
  end

  describe "retire (SK16)" do
    test "SK16 only an approved version is retired, with a reason, and the history keeps it" do
      assert {:ok, %{state: :retired, retired_by: "marta", reason: "leaks tokens"} = r} =
               SkillVersion.retire(version("1.0.0"), "marta", @later, " leaks tokens ")

      assert [:published, :approved, :retired] = Enum.map(r.history, & &1.kind)

      assert {:error, %{code: :reason_required}} =
               SkillVersion.retire(version("1.0.0"), "marta", @later, " ")

      for state <- [:pending, :rejected, :retired] do
        assert {:error, %{code: :invalid_transition}} =
                 SkillVersion.retire(version("1.0.0", state), "marta", @later, "x")
      end
    end

    test "SK16 a retired version is never offered: the previous approved one is again" do
      versions = [version("1.0.0"), version("2.0.0", :retired)]
      assert %{version: "1.0.0"} = SkillVersion.latest_approved(versions)
      assert SkillVersion.latest_approved([version("2.0.0", :retired)]) == nil
    end
  end

  describe "what an agent carries (SK14)" do
    test "SK14 an agent is the member plus the key: two agents of one person are two installs" do
      a = install("pedro", "key_a", "1.0.0")
      b = install("pedro", "key_b", "1.0.0")
      assert SkillInstall.same_agent?(a, a)
      refute SkillInstall.same_agent?(a, b)
    end

    test "SK14 reporting the same version again changes nothing; a new one is a new history entry" do
      i = install("pedro", "key_a", "1.0.0")
      assert {:ok, ^i, false} = SkillInstall.report(i, version("1.0.0"), :stable, @later)
      assert {:ok, i2, true} = SkillInstall.report(i, version("1.1.0"), :stable, @later)
      assert i2.version == "1.1.0"
      assert [:installed, :installed] = Enum.map(i2.history, & &1.kind)
    end

    test "SK14 a trial is kept apart: it never becomes the version the agent carries" do
      i = install("pedro", "key_a", "1.0.0")
      pending = version("1.1.0", :pending)
      trial = SkillInstall.report_trial(i, pending, @later)
      assert trial.version == "1.0.0"
      assert trial.trial_version == "1.1.0"
      assert List.last(trial.history).kind == :trial_reported

      bare =
        SkillInstall.new(%{
          id: "i",
          skill_id: "s",
          area: "a",
          actor: "x",
          key_id: "k",
          key_name: "k",
          at: @at
        })

      only_trial = SkillInstall.report_trial(bare, pending, @later)
      refute SkillInstall.official?(only_trial)
    end

    test "SK14 only an approved or retired version can be reported as installed" do
      i =
        SkillInstall.new(%{
          id: "i",
          skill_id: "s",
          area: "a",
          actor: "x",
          key_id: "k",
          key_name: "k",
          at: @at
        })

      for state <- [:pending, :rejected] do
        assert {:error, %{code: :not_installable}} =
                 SkillInstall.report(i, version("1.0.0", state), :stable, @later)
      end

      assert {:ok, _, true} = SkillInstall.report(i, version("1.0.0", :retired), :stable, @later)
    end

    test "SK13 the channel an agent follows is stable or beta" do
      i =
        SkillInstall.new(%{
          id: "i",
          skill_id: "s",
          area: "a",
          actor: "x",
          key_id: "k",
          key_name: "k",
          at: @at
        })

      assert {:error, %{code: :invalid_input}} =
               SkillInstall.report(i, version("1.0.0"), :nightly, @later)
    end
  end

  describe "who is behind (SK15)" do
    test "SK15 behind means the agent carries less than what its channel offers" do
      versions = [version("1.0.0"), version("2.0.0")]
      assert :behind = Tracking.standing(install("pedro", "a", "1.0.0"), versions)
      assert :current = Tracking.standing(install("pedro", "b", "2.0.0"), versions)
    end

    test "SK15 an agent on stable is not behind a beta, one on beta is" do
      versions = [version("1.0.0"), version("2.0.0", :approved, :beta)]
      assert :current = Tracking.standing(install("pedro", "a", "1.0.0", :stable), versions)
      assert :behind = Tracking.standing(install("pedro", "b", "1.0.0", :beta), versions)
    end

    test "SK15 carrying a retired version is behind (it must go back) even with nothing to go back to" do
      versions = [version("1.0.0"), version("2.0.0", :retired)]
      assert :retired = Tracking.standing(install_of(versions, "2.0.0"), versions)

      assert :retired =
               Tracking.standing(install_of([version("2.0.0", :retired)], "2.0.0"), [
                 version("2.0.0", :retired)
               ])
    end

    test "SK15 carrying more than what the channel offers (a beta kept on stable) is not behind" do
      versions = [version("1.0.0"), version("2.0.0", :approved, :beta)]
      i = install_of(versions, "2.0.0", :stable)
      assert :current = Tracking.standing(i, versions)
    end

    test "SK15 a trial and an agent that reported nothing are not behind" do
      versions = [version("1.0.0")]

      bare =
        SkillInstall.new(%{
          id: "i",
          skill_id: "s",
          area: "a",
          actor: "x",
          key_id: "k",
          key_name: "k",
          at: @at
        })

      assert :none = Tracking.standing(bare, versions)

      assert :none =
               Tracking.standing(
                 SkillInstall.report_trial(bare, version("2.0.0", :pending), @later),
                 versions
               )
    end
  end

  describe "who it applies to (SK17)" do
    test "SK17 without an audience it applies to every agent; with one, to its roles and people" do
      all = skill()
      assert Skill.applies_to?(all, %{id: "pedro", roles: ["role:employee"]})

      narrow = skill(%{audience: %{roles: ["role:partner"], people: ["pedro"]}})
      assert Skill.applies_to?(narrow, %{id: "marta", roles: ["role:partner"]})
      assert Skill.applies_to?(narrow, %{id: "pedro", roles: ["role:employee"]})
      refute Skill.applies_to?(narrow, %{id: "rosa", roles: ["role:quality-lead"]})
    end

    test "SK17 the report counts per version, who is behind and who has nothing, only among who it applies to" do
      versions = [version("1.0.0"), version("2.0.0")]

      installs = [
        install("pedro", "a", "1.0.0"),
        install("pedro", "b", "2.0.0"),
        install("marta", "a", "2.0.0"),
        install("rosa", "a", "1.0.0")
      ]

      actors = [
        %{id: "pedro", roles: []},
        %{id: "marta", roles: []},
        %{id: "luis", roles: []},
        %{id: "rosa", roles: []}
      ]

      narrow = skill(%{audience: %{roles: [], people: ["pedro", "marta", "luis"]}})
      report = Tracking.report(narrow, versions, installs, actors)

      assert report.by_version == %{"1.0.0" => 2, "2.0.0" => 2}
      assert [%{actor: "pedro", key_id: "a", version: "1.0.0"}] = report.behind
      assert report.missing == ["luis"]
    end

    test "SK17 an agent of a person who carries it elsewhere is not missing: the person has it" do
      versions = [version("1.0.0")]
      installs = [install("pedro", "a", "1.0.0")]
      report = Tracking.report(skill(), versions, installs, [%{id: "pedro", roles: []}])
      assert report.missing == []
      assert report.behind == []
    end
  end

  defp install_of(versions, number, channel \\ :stable) do
    v = Enum.find(versions, &(&1.version == number))

    base =
      SkillInstall.new(%{
        id: "i",
        skill_id: "skill_1",
        area: "projects",
        actor: "pedro",
        key_id: "a",
        key_name: "a",
        at: @at
      })

    {:ok, i, _} = SkillInstall.report(base, v, channel, @later)
    i
  end
end
