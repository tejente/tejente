defmodule Tejente.Knowledge.SkillsDomainTest do
  @moduledoc "SK1, SK2, SK4, SK9 (plan 2026-12-17-skill-library): the pure aggregates of the skill library."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}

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

  defp package,
    do: %{
      document_id: "document_1",
      document_version: 1,
      name: "review-plans.zip",
      media_type: "application/zip",
      size: 10,
      sha256: "sha256:" <> String.duplicate("a", 64)
    }

  defp version(extra \\ %{}) do
    {:ok, v} =
      SkillVersion.publish(
        Map.merge(
          %{
            id: "skillv_1",
            skill_id: "skill_1",
            area: "projects",
            version: "1.0.0",
            notes: "First one",
            package: package(),
            by: "ana",
            at: @at
          },
          extra
        )
      )

    v
  end

  describe "Skill" do
    test "SK1 belongs to one area, has a slug name, and keeps no owner of its own" do
      s = skill()
      assert %Skill{id: "skill_1", area: "projects", name: "review-plans", created_by: "ana"} = s
      refute Map.has_key?(s, :owner)

      for bad <- ["", "a", "Review Plans", "-x", "x_y", String.duplicate("a", 65), nil] do
        assert {:error, %{code: :invalid_input}} =
                 Skill.create(%{id: "s", area: "a", name: bad, by: "ana", at: @at})
      end
    end

    test "SK9 level is optional and the audience is every agent of the area by default" do
      s = skill()
      assert s.level == :optional
      assert s.audience == %{roles: [], people: []}
      assert Skill.audience_all?(s)
    end

    test "SK9 level and audience are stored when the owner gives them, and checked" do
      s = skill(%{level: :required, audience: %{roles: ["role:partner"], people: ["pedro"]}})
      assert s.level == :required
      assert s.audience == %{roles: ["role:partner"], people: ["pedro"]}
      refute Skill.audience_all?(s)

      assert {:error, %{code: :invalid_input}} =
               Skill.create(%{
                 id: "s",
                 area: "a",
                 name: "ok-name",
                 by: "ana",
                 at: @at,
                 level: :mandatory
               })

      assert {:error, %{code: :invalid_input}} =
               Skill.create(%{
                 id: "s",
                 area: "a",
                 name: "ok-name",
                 by: "ana",
                 at: @at,
                 audience: %{roles: ["partner"]}
               })
    end

    test "SK9 defining level and audience again changes only those" do
      s = skill()

      assert {:ok, changed} =
               Skill.define(s, %{level: :recommended, audience: %{roles: ["role:partner"]}})

      assert changed.level == :recommended
      assert changed.audience == %{roles: ["role:partner"], people: []}
      assert changed.name == s.name
    end
  end

  describe "SkillVersion" do
    test "SK2 is published pending, with notes, a package and a first history entry" do
      v = version()

      assert %SkillVersion{
               state: :pending,
               version: "1.0.0",
               notes: "First one",
               publisher: "ana"
             } = v

      assert v.package.sha256 == package().sha256
      assert [%{kind: :published, by: "ana", at: @at}] = v.history
    end

    test "SK4 only a semantic version MAJOR.MINOR.PATCH is accepted" do
      for good <- ["0.0.1", "1.2.3", "10.20.30", "1.0.0-rc.1"] do
        assert {:ok, _} = SkillVersion.parse(good)
      end

      for bad <- ["1.0", "v1.0.0", "1", "1.0.0+build", "01.0.0", "", nil, "latest", "1.0.0.0"] do
        assert {:error, %{code: :invalid_version}} = SkillVersion.parse(bad)
      end

      assert {:error, %{code: :invalid_version}} =
               SkillVersion.publish(%{
                 id: "v",
                 skill_id: "s",
                 area: "a",
                 version: "1.0",
                 package: package(),
                 by: "ana",
                 at: @at
               })
    end

    test "SK4 a version must be greater than every one published, in any state" do
      pending = version(%{version: "1.2.0"})

      {:ok, rejected} =
        SkillVersion.reject(version(%{id: "skillv_2", version: "1.5.0"}), "ana", @later, "no")

      {:ok, approved} =
        SkillVersion.approve(version(%{id: "skillv_3", version: "1.1.0"}), "ana", @later)

      existing = [pending, rejected, approved]

      assert :ok = SkillVersion.check_newer("1.5.1", existing)
      assert :ok = SkillVersion.check_newer("2.0.0", existing)
      assert :ok = SkillVersion.check_newer("0.0.1", [])

      for not_greater <- ["1.5.0", "1.4.9", "1.0.0", "1.2.0"] do
        assert {:error, %{code: :version_not_greater, message: msg}} =
                 SkillVersion.check_newer(not_greater, existing)

        assert msg =~ "1.5.0"
      end
    end

    test "SK4 compares numbers, not text, and a release is greater than its prerelease" do
      assert {:error, %{code: :version_not_greater}} =
               SkillVersion.check_newer("1.9.0", [version(%{version: "1.10.0"})])

      assert :ok = SkillVersion.check_newer("1.0.0", [version(%{version: "1.0.0-rc.1"})])

      assert {:error, %{code: :version_not_greater}} =
               SkillVersion.check_newer("1.0.0-rc.1", [version()])
    end

    test "SK5 pending goes to approved or rejected, once, and the history says who and when" do
      v = version()
      assert {:ok, a} = SkillVersion.approve(v, "marta", @later)
      assert a.state == :approved
      assert [_, %{kind: :approved, by: "marta", at: @later}] = a.history

      assert {:ok, r} = SkillVersion.reject(v, "marta", @later, "  falta el script de pruebas  ")
      assert r.state == :rejected

      assert [_, %{kind: :rejected, by: "marta", reason: "falta el script de pruebas"}] =
               r.history

      for done <- [a, r] do
        assert {:error, %{code: :invalid_transition}} =
                 SkillVersion.approve(done, "marta", @later)

        assert {:error, %{code: :invalid_transition}} =
                 SkillVersion.reject(done, "marta", @later, "x")
      end
    end

    test "SK5 rejecting needs a reason" do
      for blank <- [nil, "", "   "] do
        assert {:error, %{code: :reason_required}} =
                 SkillVersion.reject(version(), "marta", @later, blank)
      end
    end

    test "SK7 a review download is an entry of the history with who, when and the key" do
      v = version()
      downloaded = SkillVersion.downloaded_for_review(v, "marta", @later, "key-1")

      assert [
               _,
               %{kind: :downloaded_for_review, by: "marta", at: @later, detail: %{key: "key-1"}}
             ] = downloaded.history

      assert downloaded.state == :pending
    end

    test "SK7 only a pending version can be downloaded for review" do
      {:ok, a} = SkillVersion.approve(version(), "marta", @later)
      assert SkillVersion.reviewable?(version())
      refute SkillVersion.reviewable?(a)
    end

    test "SK6 the latest approved version is the greatest approved, never a pending one" do
      {:ok, a1} = SkillVersion.approve(version(%{id: "skillv_1", version: "1.0.0"}), "m", @later)
      {:ok, a2} = SkillVersion.approve(version(%{id: "skillv_2", version: "1.10.0"}), "m", @later)
      pending = version(%{id: "skillv_3", version: "2.0.0"})

      assert SkillVersion.latest_approved([a1, pending, a2]).id == "skillv_2"
      assert SkillVersion.latest_approved([pending]) == nil
      assert SkillVersion.latest_approved([]) == nil
    end
  end
end
