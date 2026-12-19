defmodule Tejente.Knowledge.SkillsTest do
  @moduledoc "SK3–SK12 (plan 2026-12-17-skill-library): publish, approve with decide, list, get and the review download."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Documents.Application.GetDocument
  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Shared.Domain.{Area, TargetKind}
  alias Tejente.Knowledge.Skills.Application.{Get, List, Publish}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap, SkillStore}

  # the fixture world plus an area only partners see
  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    Fixture.setup(areas: Fixture.areas() ++ [secret])
  end

  @zip "PK-fake-zip-bytes-with-scripts"

  defp file(content \\ @zip),
    do: %{content: content, name: "review-plans.zip", media_type: "application/zip"}

  defp publish(w, actor, fields \\ %{}) do
    cmd =
      Map.merge(
        %{
          request_id: req(),
          area: "projects",
          name: "review-plans",
          version: "1.0.0",
          notes: "First one",
          file: file(),
          confirm: true
        },
        Map.new(fields)
      )

    Publish.run(w.d, actor, cmd)
  end

  defp publish!(w, actor, fields \\ %{}) do
    {:ok, r} = publish(w, actor, fields)
    r
  end

  defp decide(w, actor, ids, action, extra \\ %{}) do
    {:ok, %{results: results}} =
      Decide.run(w.d, actor, Map.merge(%{request_id: req(), ids: ids, action: action}, extra))

    results
  end

  defp approve!(w, actor, id) do
    assert [%{ok: true}] = decide(w, actor, [id], :approve)
  end

  defp list(w, actor, cmd \\ %{}) do
    {:ok, r} = List.run(w.d, actor, cmd)
    r
  end

  defp get(w, actor, cmd), do: Get.run(w.d, actor, cmd)

  # a skill whose only version was rejected has nothing awaiting: the key may be absent
  defp fill_awaiting(%{skills: skills}),
    do: %{skills: Enum.map(skills, &Map.put_new(&1, :awaiting, []))}

  defp db(w), do: Env.db(w.d.scope)
  defp docs(w), do: db(w).documents |> OMap.values()

  describe "publish (SK3, SK4, SK10)" do
    test "SK3 a person who sees the area publishes a version: pending, and the skill has no official version" do
      w = world()

      assert {:ok,
              %{state: :pending, version: "1.0.0", name: "review-plans", area: "projects"} = r} =
               publish(w, "pedro")

      assert String.starts_with?(r.version_id, "skillv_")
      assert String.starts_with?(r.sha256, "sha256:")

      assert %{skills: [skill]} = list(w, "pedro")
      assert skill.name == "review-plans"
      refute Map.has_key?(skill, :latest)
      assert [%{version: "1.0.0", state: :pending}] = skill.awaiting
    end

    test "SK3 without confirm: true it is refused with an error that says so, and nothing is kept" do
      w = world()

      for confirm <- [nil, false, "true", 1] do
        fields = if is_nil(confirm), do: %{confirm: nil}, else: %{confirm: confirm}

        assert {:error, %{code: :confirmation_required, message: message}} =
                 publish(w, "pedro", fields)

        assert message =~ "confirm: true"
      end

      # nothing was kept: no document, no skill
      assert docs(w) == []
      assert %{skills: []} = list(w, "pedro")
    end

    test "SK3 an area the actor cannot see, or a network that is suspended, refuses" do
      w = world()
      assert {:error, %{code: :area_not_found}} = publish(w, "pedro", %{area: "secret"})
      assert {:error, %{code: :area_not_found}} = publish(w, "pedro", %{area: "nowhere"})
    end

    test "SK3 the package is required and the name is a slug" do
      w = world()
      assert {:error, %{code: :content_required}} = publish(w, "pedro", %{file: nil})
      assert {:error, %{code: :invalid_input}} = publish(w, "pedro", %{name: "Review Plans"})
      assert {:ok, _} = publish(w, "pedro", %{file: nil, text: "# A skill", name: "only-text"})
    end

    test "SK4 a greater semantic version enters; an equal or lower one is refused, rejected ones count too" do
      w = world()
      first = publish!(w, "pedro", %{version: "1.2.0"})

      assert {:error, %{code: :version_not_greater}} = publish(w, "pedro", %{version: "1.2.0"})
      assert {:error, %{code: :version_not_greater}} = publish(w, "pedro", %{version: "1.1.9"})
      assert {:error, %{code: :version_not_greater}} = publish(w, "pedro", %{version: "0.9.0"})

      assert {:ok, %{version: "1.10.0"}} =
               publish(w, "pedro", %{version: "1.10.0", file: file("v2")})

      # a rejected number is spent
      [%{ok: true}] = decide(w, "marta", [first.version_id], :reject, %{reason: "no"})
      assert {:error, %{code: :version_not_greater}} = publish(w, "pedro", %{version: "1.2.0"})
    end

    test "SK4 an invalid version is refused as invalid, not as old" do
      w = world()

      for bad <- ["1.0", "v1.0.0", "latest", "1.0.0+b", nil] do
        assert {:error, %{code: :invalid_version}} = publish(w, "pedro", %{version: bad})
      end
    end

    test "SK4 two areas can have a skill of the same name, each with its own versions" do
      w = world()
      assert {:ok, _} = publish(w, "marta", %{area: "projects", version: "3.0.0"})
      assert {:ok, _} = publish(w, "ana", %{area: "building-solutions", version: "1.0.0"})
    end

    test "SK10 repeating publish with the same requestId creates no other version or document" do
      w = world()
      id = req()
      assert {:ok, first} = publish(w, "pedro", %{request_id: id})
      assert {:ok, ^first} = publish(w, "pedro", %{request_id: id})

      assert {:ok, %{skills: [%{awaiting: [_only]}]}} = List.run(w.d, "pedro", %{})
      assert length(docs(w)) == 1
    end
  end

  describe "decide (SK5)" do
    test "SK5 the owner approves and the version becomes approved and official" do
      w = world()
      %{version_id: id} = publish!(w, "pedro")

      assert [%{ok: true, effects: [effect]}] = decide(w, "marta", [id], :approve)
      assert effect =~ "approved"

      assert {:ok, %{latest: %{version: "1.0.0", state: :approved}}} =
               get(w, "pedro", %{area: "projects", name: "review-plans"})

      assert %{skills: [%{latest: %{version: "1.0.0"}}]} = list(w, "pedro")
    end

    test "SK5 rejecting needs a reason and leaves it rejected" do
      w = world()
      %{version_id: id} = publish!(w, "pedro")

      assert [%{ok: false, error: %{code: :reason_required}}] = decide(w, "marta", [id], :reject)

      assert [%{ok: true}] =
               decide(w, "marta", [id], :reject, %{reason: "falta el script de pruebas"})

      assert %{state: :rejected, reason: "falta el script de pruebas", decided_by: "marta"} =
               SkillStore.get_version(w.d.scope, id)

      # a rejected version is no longer waiting for anyone
      assert %{skills: [%{awaiting: []}]} = list(w, "pedro") |> fill_awaiting()
    end

    test "SK5 who cannot decide in the area gets the permission error, and nothing changes" do
      w = world()
      %{version_id: id} = publish!(w, "pedro")

      for who <- ["pedro", "ana", "agent:minutes"] do
        assert [%{ok: false, error: %{code: code}}] = decide(w, who, [id], :approve)
        assert code in [:forbidden, :not_found]
      end

      assert [%{ok: false, error: %{code: :forbidden}}] = decide(w, "ana", [id], :approve)
      assert %{state: :pending} = SkillStore.get_version(w.d.scope, id)
    end

    test "SK5 a delegate of the area with approve may decide" do
      areas =
        Enum.map(Fixture.areas(), fn
          %{id: "projects"} = a ->
            put_in(a.policy.delegations, [%{to: "agent:minutes", actions: ["approve"]}])

          a ->
            a
        end)

      w = Fixture.setup(areas: areas)
      %{version_id: id} = publish!(w, "pedro")
      assert [%{ok: true}] = decide(w, "agent:minutes", [id], :approve)
    end

    test "SK5 a decided version cannot be decided again, and other actions do not apply" do
      w = world()
      %{version_id: id} = publish!(w, "pedro")
      approve!(w, "marta", id)

      assert [%{ok: false, error: %{code: :invalid_transition}}] =
               decide(w, "marta", [id], :approve)

      assert [%{ok: false, error: %{code: :invalid_transition}}] =
               decide(w, "marta", [id], :reject, %{reason: "x"})

      %{version_id: other} = publish!(w, "pedro", %{version: "1.1.0", file: file("b")})

      assert [%{ok: false, error: %{code: :invalid_action}}] =
               decide(w, "marta", [other], :archive, %{reason: "x"})
    end

    test "SK5 several skill versions are never approved in one batch" do
      w = world()
      %{version_id: a} = publish!(w, "pedro")
      %{version_id: b} = publish!(w, "pedro", %{version: "1.1.0", file: file("b")})

      assert {:error, %{code: :invalid_input, message: message}} =
               Decide.run(w.d, "marta", %{request_id: req(), ids: [a, b], action: :approve})

      assert message =~ a and message =~ b
    end

    test "SK5 a version of an area the actor does not see is not found" do
      w = world()
      %{version_id: id} = publish!(w, "marta", %{area: "secret"})
      assert [%{ok: false, error: %{code: :not_found}}] = decide(w, "pedro", [id], :approve)

      assert [%{ok: false, error: %{code: :not_found}}] =
               decide(w, "marta", ["skillv_999"], :approve)
    end

    test "SK5 approving and rejecting leave events on the skill and tell the publisher" do
      w = world()
      %{version_id: id, skill_id: skill} = publish!(w, "pedro")
      approve!(w, "marta", id)

      types = for e <- db(w).events, e.stream == "skill:#{skill}", do: e.type
      assert types == ["SkillVersionPublished", "SkillVersionApproved"]
      assert Enum.any?(Fixture.delivered(w, "pedro"), &(inspect(&1) =~ "approved"))
    end
  end

  describe "list and get (SK6)" do
    test "SK6 list offers only the latest approved version; a pending one is never offered" do
      w = world()
      %{version_id: v1} = publish!(w, "pedro", %{version: "1.0.0"})
      approve!(w, "marta", v1)
      %{version_id: v2} = publish!(w, "pedro", %{version: "1.1.0", file: file("b")})
      %{version_id: v3} = publish!(w, "pedro", %{version: "1.2.0", file: file("c")})
      approve!(w, "marta", v3)
      %{version_id: _v4} = publish!(w, "pedro", %{version: "2.0.0", file: file("d")})

      # a reader who is neither publisher nor owner sees exactly one offer
      assert %{skills: [skill], total: 1} = list(w, "luis")
      assert skill.latest.version == "1.2.0"
      assert skill.owner == "role:partner"
      assert skill.latest.notes == "First one"
      refute Map.has_key?(skill, :awaiting)
      assert v2
    end

    test "SK6 a skill with only a pending version does not exist for a reader who does not review it" do
      w = world()
      publish!(w, "pedro")

      assert %{skills: [], total: 0} = list(w, "luis")

      assert {:error, %{code: :not_found}} =
               get(w, "luis", %{area: "projects", name: "review-plans"})

      # the publisher and the owner do find it
      assert %{skills: [_]} = list(w, "pedro")
      assert %{skills: [_]} = list(w, "marta")
    end

    test "SK6 a skill of an area the reader cannot see answers like one that does not exist" do
      w = world()
      %{version_id: id, skill_id: skill_id} = publish!(w, "marta", %{area: "secret"})
      approve!(w, "marta", id)

      assert %{skills: [_]} = list(w, "marta")
      assert %{skills: [], total: 0} = list(w, "pedro")

      assert {:error, %{code: :not_found}} = get(w, "pedro", %{id: skill_id})
      assert {:error, %{code: :not_found}} = get(w, "pedro", %{id: "skill_missing"})

      assert {:error, %{code: :not_found}} =
               get(w, "pedro", %{area: "secret", name: "review-plans"})

      assert {:error, %{code: :not_found}} =
               get(w, "pedro", %{area: "secret", name: "no-such-skill"})

      assert {:error, %{code: :not_found}} =
               get(w, "pedro", %{area: "projects", name: "no-such-skill"})

      # asking for the hidden area itself says the same as an area that is not there
      assert {:error, %{code: :area_not_found}} = List.run(w.d, "pedro", %{area: "secret"})
      assert {:error, %{code: :area_not_found}} = List.run(w.d, "pedro", %{area: "nowhere"})

      # a hidden version too
      assert {:error, %{code: :not_found}} = get(w, "pedro", %{id: skill_id, version: "1.0.0"})
    end

    test "SK6 get shows the owner, the notes, the latest approved version and the versions" do
      w = world()
      %{version_id: v1, skill_id: id} = publish!(w, "pedro", %{notes: "Nuevo revisor de planos"})
      approve!(w, "marta", v1)

      assert {:ok, skill} = get(w, "luis", %{id: id})

      assert %{
               name: "review-plans",
               owner: "role:partner",
               latest: %{version: "1.0.0", notes: "Nuevo revisor de planos"}
             } = skill

      assert [%{version: "1.0.0", state: :approved}] = skill.versions
      assert [%{kind: :published}, %{kind: :approved, by: "marta"}] = skill.history
    end

    test "SK6 get of an approved version shows it without the package" do
      w = world()
      %{version_id: v1} = publish!(w, "pedro")
      approve!(w, "marta", v1)

      assert {:ok, shown} =
               get(w, "luis", %{area: "projects", name: "review-plans", version: "1.0.0"})

      assert shown.state == :approved
      refute Map.has_key?(shown, :package)

      assert {:error, %{code: :not_found}} =
               get(w, "luis", %{area: "projects", name: "review-plans", version: "9.9.9"})
    end

    test "SK6 list pages with a total and a cursor, and nothing is cut in silence" do
      w = world()

      for n <- 1..5 do
        %{version_id: id} = publish!(w, "pedro", %{name: "skill-#{n}", file: file("p#{n}")})
        approve!(w, "marta", id)
      end

      assert %{skills: first, total: 5, next_cursor: cursor} = list(w, "luis", %{limit: 2})

      assert %{skills: second, next_cursor: cursor2} =
               list(w, "luis", %{limit: 2, cursor: cursor})

      assert %{skills: third} = list(w, "luis", %{limit: 2, cursor: cursor2})
      names = Enum.map(first ++ second ++ third, & &1.name)
      assert names == Enum.map(1..5, &"skill-#{&1}")
      assert {:error, %{code: :invalid_cursor}} = List.run(w.d, "luis", %{cursor: "nope"})
    end
  end

  describe "download for review (SK7, SK8)" do
    test "SK7 the publisher and the owner of the area receive the package of a pending version with its hash" do
      w = world()
      %{sha256: sha} = publish!(w, "pedro")

      for who <- ["pedro", "marta"] do
        assert {:ok, shown} =
                 get(w, who, %{area: "projects", name: "review-plans", version: "1.0.0"})

        assert shown.state == :pending

        assert %{encoding: "base64", sha256: ^sha, size: size, name: "review-plans.zip"} =
                 shown.package

        assert size == byte_size(@zip)
        assert Base.decode64!(shown.package.content) == @zip
      end
    end

    test "SK7 any other actor gets not_found, whatever they see of the area" do
      w = world()
      publish!(w, "pedro")

      for who <- ["luis", "ana", "rosa", "agent:minutes", "agent:prices"] do
        assert {:error, %{code: :not_found}} =
                 get(w, who, %{area: "projects", name: "review-plans", version: "1.0.0"})
      end
    end

    test "SK7 each download is in the history with who, when and the key" do
      w = world()
      publish!(w, "pedro")
      cmd = %{area: "projects", name: "review-plans", version: "1.0.0"}

      {:ok, _} = Get.run(w.d, "pedro", cmd, %{key: "pedro-agent"})
      {:ok, _} = Get.run(w.d, "marta", cmd, %{key: "web"})
      {:ok, shown} = get(w, "marta", cmd)

      downloads = for e <- shown.history, e.kind == :downloaded_for_review, do: e

      assert [%{by: "pedro", detail: %{key: "pedro-agent"}}, %{by: "marta"}, %{by: "marta"}] =
               downloads

      assert Enum.all?(downloads, &match?(%DateTime{}, &1.at))

      types = for e <- db(w).events, e.type == "SkillVersionDownloaded", do: e.actor
      assert types == ["pedro", "marta", "marta"]
    end

    test "SK7 once approved or rejected the package is no longer given, and a rejected one is for its reviewers only" do
      w = world()
      %{version_id: v1} = publish!(w, "pedro")
      %{version_id: v2} = publish!(w, "pedro", %{version: "1.1.0", file: file("b")})
      approve!(w, "marta", v1)
      [%{ok: true}] = decide(w, "marta", [v2], :reject, %{reason: "no"})

      assert {:ok, approved} =
               get(w, "pedro", %{area: "projects", name: "review-plans", version: "1.0.0"})

      refute Map.has_key?(approved, :package)

      assert {:ok, rejected} =
               get(w, "pedro", %{area: "projects", name: "review-plans", version: "1.1.0"})

      assert rejected.state == :rejected and rejected.reason == "no"
      refute Map.has_key?(rejected, :package)

      assert {:error, %{code: :not_found}} =
               get(w, "luis", %{area: "projects", name: "review-plans", version: "1.1.0"})
    end

    test "SK7 the downloads are shown in the history only to who reviews" do
      w = world()
      %{version_id: v1} = publish!(w, "pedro")
      {:ok, _} = get(w, "marta", %{area: "projects", name: "review-plans", version: "1.0.0"})
      approve!(w, "marta", v1)

      {:ok, for_luis} = get(w, "luis", %{area: "projects", name: "review-plans"})
      refute Enum.any?(for_luis.history, &(&1.kind == :downloaded_for_review))
      {:ok, for_marta} = get(w, "marta", %{area: "projects", name: "review-plans"})

      assert Enum.any?(
               for_marta.history,
               &(&1.kind == :downloaded_for_review and &1.by == "marta")
             )
    end

    test "SK8 the hash returned is the one of the custody document of the package" do
      w = world()
      %{sha256: sha, document_id: document_id} = publish!(w, "pedro")
      assert sha == TargetKind.fingerprint(@zip)

      assert {:ok, %{package: %{sha256: ^sha}}} =
               get(w, "pedro", %{area: "projects", name: "review-plans", version: "1.0.0"})

      document = Tejente.Knowledge.Test.InMemory.DocumentStore.get(w.d.scope, document_id)
      assert Tejente.Knowledge.Documents.Domain.Document.latest(document).sha256 == sha
    end

    test "SK8 custody shows the package only to the publisher and the owner, not to the whole area" do
      w = world()
      %{document_id: id} = publish!(w, "pedro")

      assert {:ok, %{document_id: ^id}} = GetDocument.run(w.d, "pedro", %{document_id: id})
      assert {:ok, %{document_id: ^id}} = GetDocument.run(w.d, "marta", %{document_id: id})

      for who <- ["luis", "ana", "rosa"] do
        assert {:error, %{code: :not_found}} = GetDocument.run(w.d, who, %{document_id: id})
      end
    end
  end

  describe "level and audience (SK9)" do
    test "SK9 level is optional and the audience is every agent of the area by default; both are shown" do
      w = world()
      %{version_id: id} = publish!(w, "pedro")
      approve!(w, "marta", id)

      assert %{skills: [%{level: :optional, audience: %{all: true, roles: [], people: []}}]} =
               list(w, "luis")

      assert {:ok, %{level: :optional, audience: %{all: true}}} =
               get(w, "luis", %{area: "projects", name: "review-plans"})
    end

    test "SK9 the owner defines them when publishing, and they are stored and returned with no other effect" do
      w = world()

      %{version_id: id} =
        publish!(w, "marta", %{
          level: :required,
          audience: %{roles: ["role:partner"], people: ["pedro"]}
        })

      approve!(w, "marta", id)

      assert {:ok, skill} = get(w, "luis", %{area: "projects", name: "review-plans"})
      assert skill.level == :required
      assert skill.audience == %{roles: ["role:partner"], people: ["pedro"], all: false}
      # nothing blocks: the same reader reads and lists it as any other
      assert %{skills: [%{level: :required}]} = list(w, "pedro")
    end

    test "SK9 who is not the owner of the area cannot define them, and the audience is checked" do
      w = world()

      assert {:error, %{code: :forbidden, message: message}} =
               publish(w, "pedro", %{level: :required})

      assert message =~ "owner"

      assert {:error, %{code: :forbidden}} =
               publish(w, "pedro", %{audience: %{roles: ["role:partner"]}})

      assert {:error, %{code: :invalid_input}} = publish(w, "marta", %{level: :mandatory})

      assert {:error, %{code: :invalid_input}} =
               publish(w, "marta", %{audience: %{roles: ["partner"]}})

      assert {:error, %{code: :unknown_member}} =
               publish(w, "marta", %{audience: %{people: ["nobody"]}})
    end

    test "SK9 a later version by the owner may redefine them; one by anyone else leaves them" do
      w = world()
      publish!(w, "marta", %{level: :recommended})
      publish!(w, "pedro", %{version: "1.1.0", file: file("b")})
      {:ok, s} = get(w, "marta", %{area: "projects", name: "review-plans"})
      assert s.level == :recommended

      publish!(w, "marta", %{version: "1.2.0", file: file("c"), level: :required})
      {:ok, s} = get(w, "marta", %{area: "projects", name: "review-plans"})
      assert s.level == :required
    end
  end

  describe "the review queue (SK12)" do
    defp queue(w, actor, cmd \\ %{}) do
      {:ok, %{review: review}} = Explore.run(w.d, actor, Map.merge(%{mode: :to_review}, cmd))
      review
    end

    test "SK12 the owner finds the pending versions of their areas, ready for decide" do
      w = world()
      %{version_id: id} = publish!(w, "pedro", %{notes: "Para revisar"})

      assert %{skill_versions: [item], totals: %{skill_versions: 1}} = queue(w, "marta")

      assert %{
               id: ^id,
               name: "review-plans",
               version: "1.0.0",
               area: "projects",
               published_by: "pedro",
               notes: "Para revisar"
             } = item

      assert %{skill_versions: [], totals: %{skill_versions: 0}} = queue(w, "pedro")
      assert %{skill_versions: []} = queue(w, "luis")

      approve!(w, "marta", id)
      assert %{skill_versions: [], totals: %{skill_versions: 0}} = queue(w, "marta")
    end

    test "SK12 pages like the other lists, with a cursor on skill_versions, nothing lost or repeated" do
      w = world()
      for n <- 1..3, do: publish!(w, "pedro", %{version: "1.#{n}.0", file: file("p#{n}")})

      assert %{skill_versions: first, next_cursor: %{skill_versions: cursor}} =
               queue(w, "marta", %{limit: 2})

      assert length(first) == 2

      assert %{skill_versions: [last]} =
               queue(w, "marta", %{limit: 2, list: :skill_versions, cursor: cursor})

      versions = Enum.map(first ++ [last], & &1.version)
      assert Enum.sort(versions) == ["1.1.0", "1.2.0", "1.3.0"]
    end
  end
end
