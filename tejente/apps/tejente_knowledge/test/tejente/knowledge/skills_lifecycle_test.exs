defmodule Tejente.Knowledge.SkillsLifecycleTest do
  @moduledoc """
  SK26–SK29, SK31 (plan 2026-12-17-skill-library, section 12): archive and reactivate, the deadline of a
  required skill, compatibility with the agent and the panel read model. In-memory world; no network.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Handoffs.Application.{Inbox, Send}
  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Shared.Domain.{Area, TargetKind}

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

  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, SkillStore}

  @zip1 "PK-version-one"
  @zip2 "PK-version-two"
  @agent_a %{key: "claude-code", key_id: "key_a"}
  @agent_b %{key: "muse", key_id: "key_b"}
  @skill %{area: "projects", name: "review-plans"}

  # marta owns `projects`; ana is a delegate who may approve there; luis is nobody's owner
  defp world do
    projects = %Area{
      id: "projects",
      owner: "role:partner",
      policy:
        Fixture.policy(
          level: :open,
          delegations: [%{to: "ana", actions: ["approve"]}]
        )
    }

    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    others = Enum.reject(Fixture.areas(), &(&1.id == "projects"))
    Fixture.setup(areas: others ++ [projects, secret])
  end

  defp file(content),
    do: %{content: content, name: "review-plans.zip", media_type: "application/zip"}

  defp publish!(w, version, content, fields \\ %{}) do
    {as, fields} = Map.pop(Map.new(fields), :as, "pedro")

    cmd =
      Map.merge(
        %{
          request_id: req(),
          area: "projects",
          name: "review-plans",
          version: version,
          file: file(content),
          confirm: true
        },
        fields
      )

    {:ok, r} = Publish.run(w.d, as, cmd)
    r
  end

  defp decide(w, ids, action, extra \\ %{}, as \\ "marta") do
    {:ok, %{results: [result]}} =
      Decide.run(w.d, as, Map.merge(%{request_id: req(), ids: ids, action: action}, extra))

    result
  end

  # publishes and approves (`extra` goes to decide: channel, level, audience, deadline)
  defp release!(w, version, content, extra \\ %{}, fields \\ %{}) do
    r = publish!(w, version, content, fields)
    assert %{ok: true} = decide(w, [r.version_id], :approve, extra)
    r
  end

  defp install(w, actor, fields \\ %{}, opts \\ @agent_a),
    do: Install.run(w.d, actor, Map.merge(@skill, Map.new(fields)), opts)

  defp report!(w, actor, version, content, opts \\ @agent_a, fields \\ %{}) do
    cmd = Map.merge(@skill, Map.merge(%{version: version, sha256: sha(content)}, fields))
    {:ok, r} = Report.run(w.d, actor, cmd, opts)
    r
  end

  defp archive(w, actor, fields \\ %{}),
    do: Archive.run(w.d, actor, Map.merge(@skill, Map.merge(%{request_id: req()}, fields)))

  defp reactivate(w, actor, fields \\ %{}),
    do: Reactivate.run(w.d, actor, Map.merge(@skill, Map.merge(%{request_id: req()}, fields)))

  defp get!(w, actor, fields \\ %{}, opts \\ %{}) do
    {:ok, r} = Get.run(w.d, actor, Map.merge(@skill, fields), opts)
    r
  end

  defp list!(w, actor, fields \\ %{}, opts \\ %{}) do
    {:ok, r} = List.run(w.d, actor, fields, opts)
    r.skills
  end

  defp inbox(w, actor, opts \\ @agent_a) do
    {:ok, %{handoffs: handoffs}} = Inbox.run(w.d, actor, %{}, opts)
    handoffs
  end

  defp sha(content), do: TargetKind.fingerprint(content)

  defp leveled(level, audience \\ %{people: ["pedro", "luis", "rosa"]}),
    do: %{level: level, audience: audience}

  # the lines of the notices a person received (they are batched per delivery)
  defp reminders(w, who) do
    for %{notice: %{items: items}} <- Fixture.delivered(w, who),
        %{summary: summary} <- items,
        summary =~ "do not have it" or summary =~ "The required skill" or
          summary =~ "deadline of the required",
        do: summary
  end

  describe "archive and reactivate (SK26)" do
    test "SK26 an archived skill leaves list and install, and keeps its versions and its history" do
      w = world()
      release!(w, "1.0.0", @zip1)
      release!(w, "2.0.0", @zip2)
      report!(w, "luis", "2.0.0", @zip2)

      assert {:ok, %{archived: true, name: "review-plans"}} =
               archive(w, "marta", %{reason: "obsolete"})

      assert [] = list!(w, "pedro")
      assert [] = list!(w, "marta")
      assert {:error, %{code: :skill_archived}} = install(w, "pedro")
      assert {:error, %{code: :skill_archived}} = Get.run(w.d, "pedro", @skill)

      assert {:error, %{code: :skill_archived}} =
               Report.run(
                 w.d,
                 "pedro",
                 Map.merge(@skill, %{version: "2.0.0", sha256: sha(@zip2)}),
                 @agent_a
               )

      # the owner still sees all of it
      assert %{archived: true, versions: versions, history: history, skill_history: [entry]} =
               get!(w, "marta")

      assert Enum.map(versions, & &1.version) == ["1.0.0", "2.0.0"]
      assert Enum.any?(history, &(&1.kind == :approved and &1.version == "2.0.0"))
      assert %{kind: :archived, by: "marta", reason: "obsolete"} = entry

      # and so does the store: nothing was deleted, and what an agent carried stays
      assert [_, _] = SkillStore.versions(w.d.scope, get!(w, "marta").id)
      assert [%{version: "2.0.0"}] = SkillStore.installs(w.d.scope, get!(w, "marta").id)
    end

    test "SK26 the owner lists the archived skills; nobody else does" do
      w = world()
      release!(w, "1.0.0", @zip1)
      archive(w, "marta")

      assert [%{name: "review-plans", archived: true}] = list!(w, "marta", %{archived: true})
      assert [%{archived: true}] = list!(w, "ana", %{archived: true})
      assert [] = list!(w, "pedro", %{archived: true})
    end

    test "SK26 reactivating offers the latest approved version again, with the history of both moves" do
      w = world()
      release!(w, "1.0.0", @zip1)
      release!(w, "2.0.0", @zip2)
      pending = publish!(w, "3.0.0", "PK-three")
      archive(w, "marta")

      assert {:ok, %{archived: false, offered: %{version: "2.0.0"}}} = reactivate(w, "marta")

      assert [%{name: "review-plans", latest: %{version: "2.0.0"}}] = list!(w, "pedro")
      assert {:ok, %{version: "2.0.0"}} = install(w, "pedro")
      # a version that waited stays pending, and is never offered
      assert %{state: :pending} = SkillStore.get_version(w.d.scope, pending.version_id)

      assert [:archived, :reactivated] =
               Enum.map(get!(w, "marta").skill_history, & &1.kind)
    end

    test "SK26 only the owner of the area or a delegate who approves archives and reactivates" do
      w = world()
      release!(w, "1.0.0", @zip1)

      for who <- ["luis", "pedro", "rosa"] do
        assert {:error, %{code: :forbidden}} = archive(w, who)
      end

      assert {:ok, %{archived: true}} = archive(w, "ana")

      for who <- ["luis", "pedro"] do
        assert {:error, %{code: :forbidden}} = reactivate(w, who)
      end

      assert {:ok, %{archived: false}} = reactivate(w, "ana")
      assert {:ok, %{archived: true}} = archive(w, "marta")
      assert {:ok, %{archived: false}} = reactivate(w, "marta")
    end

    test "SK26 a skill of an area the actor does not see is not found, archived or not" do
      w = world()
      r = publish!(w, "1.0.0", @zip1, %{area: "secret", name: "secret-plans", as: "marta"})
      assert %{ok: true} = decide(w, [r.version_id], :approve)
      hidden = %{area: "secret", name: "secret-plans"}

      assert {:error, %{code: :not_found}} =
               Archive.run(w.d, "luis", Map.put(hidden, :request_id, req()))

      assert {:error, %{code: :not_found}} =
               Reactivate.run(w.d, "luis", Map.put(hidden, :request_id, req()))

      assert {:ok, %{archived: true}} =
               Archive.run(w.d, "marta", Map.put(hidden, :request_id, req()))

      assert {:error, %{code: :not_found}} = Install.run(w.d, "luis", hidden, @agent_a)
      assert {:error, %{code: :not_found}} = Get.run(w.d, "luis", hidden)
    end

    test "SK26 archiving twice, or reactivating what is active, is refused; repeating a request answers the first" do
      w = world()
      release!(w, "1.0.0", @zip1)
      id = req()

      assert {:ok, first} = archive(w, "marta", %{request_id: id})
      assert {:ok, ^first} = archive(w, "marta", %{request_id: id})
      assert {:error, %{code: :invalid_transition}} = archive(w, "marta")
      assert {:ok, _} = reactivate(w, "marta")
      assert {:error, %{code: :invalid_transition}} = reactivate(w, "marta")
    end

    test "SK26 nothing new is published, approved or retired on an archived skill until it is reactivated" do
      w = world()
      release!(w, "1.0.0", @zip1)
      pending = publish!(w, "1.1.0", @zip2)
      archive(w, "marta")

      assert {:error, %{code: :skill_archived}} =
               Publish.run(w.d, "pedro", %{
                 request_id: req(),
                 area: "projects",
                 name: "review-plans",
                 version: "1.2.0",
                 file: file("x"),
                 confirm: true
               })

      assert %{ok: false, error: %{code: :skill_archived}} =
               decide(w, [pending.version_id], :approve)

      assert {:error, %{code: :skill_archived}} =
               Retire.run(
                 w.d,
                 "marta",
                 Map.merge(@skill, %{request_id: req(), version: "1.0.0", reason: "x"})
               )

      reactivate(w, "marta")
      assert %{ok: true} = decide(w, [pending.version_id], :approve)
    end

    test "SK26 an archived skill sends no update handoff when a pending version is approved after reactivating, and none while archived" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", @zip1)
      v2 = publish!(w, "2.0.0", @zip2)
      archive(w, "marta")

      # the rollout of a version, run by hand, sends nothing for an archived skill
      assert [] = Tejente.Knowledge.Skills.Application.Rollout.run(w.d, "marta", v2.version_id)
      assert inbox(w, "luis") == []

      reactivate(w, "marta")
      assert %{ok: true, effects: effects} = decide(w, [v2.version_id], :approve)
      assert Enum.any?(effects, &(&1 =~ "1 update handoffs sent"))
      assert [_] = inbox(w, "luis")
    end

    test "SK26 an archived required skill leaves no orphan notices: queued reminders are withdrawn and none is made" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:required))
      {:ok, %{notified: [_ | _]}} = Follow.run(w.d)

      # the reminders were queued and nobody has read them yet
      assert Enum.any?(pending_reminders(w))

      assert {:ok, %{withdrawn: n}} = archive(w, "marta")
      assert n >= 3

      assert pending_reminders(w) == []
      for who <- ["pedro", "luis", "rosa", "role:partner"], do: assert(reminders(w, who) == [])

      # and the follow-up does not make new ones
      assert {:ok, %{notified: []}} = Follow.run(w.d)
      assert pending_reminders(w) == []
      for who <- ["pedro", "luis", "rosa", "role:partner"], do: assert(reminders(w, who) == [])
      assert %{} = get!(w, "marta")
      refute Map.has_key?(get!(w, "marta"), :tracking)
    end

    test "SK26 reactivating a required skill starts its reminders again, once per skill and version" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:required))
      Follow.run(w.d)
      archive(w, "marta")
      Follow.run(w.d)
      assert reminders(w, "pedro") == []

      reactivate(w, "marta")
      assert {:ok, %{notified: [%{version: "1.0.0", people: people}]}} = Follow.run(w.d)
      assert Enum.sort(people) == ["luis", "pedro", "rosa"]
      assert [_] = reminders(w, "pedro")
      assert [_] = reminders(w, "role:partner")

      # a second pass tells nobody again
      assert {:ok, %{notified: []}} = Follow.run(w.d)
    end

    test "SK26 an agent that carried the skill is followed again once it is reactivated" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:required))
      report!(w, "luis", "1.0.0", @zip1)
      archive(w, "marta")
      release_after = reactivate(w, "marta")
      assert {:ok, _} = release_after

      v2 = publish!(w, "2.0.0", @zip2)
      assert %{ok: true} = decide(w, [v2.version_id], :approve)
      assert [_] = inbox(w, "luis")
      assert %{tracking: %{behind: [%{actor: "luis", version: "1.0.0"}]}} = get!(w, "marta")
    end
  end

  defp pending_reminders(w) do
    for item <- w.d.outbox.pending(w.d.scope, 1_000),
        item.event.type == "SkillFollowUp",
        do: item
  end

  describe "deadline (SK27)" do
    defp tomorrow(w),
      do:
        w.d
        |> Tejente.Knowledge.Shared.Application.Context.now()
        |> DateTime.to_date()
        |> Date.add(1)
        |> Date.to_iso8601()

    test "SK27 the owner sets a deadline when approving a required skill and list, get and tracking show it" do
      w = world()
      release!(w, "1.0.0", @zip1)
      deadline = Date.from_iso8601!(tomorrow(w))
      release!(w, "2.0.0", @zip2, Map.put(leveled(:required), :deadline, tomorrow(w)))
      report!(w, "luis", "1.0.0", @zip1)

      assert [%{level: :required, latest: %{version: "2.0.0", deadline: ^deadline}}] =
               list!(w, "pedro")

      view = get!(w, "pedro")
      assert %{latest: %{deadline: ^deadline}} = view
      assert Enum.find(view.versions, &(&1.version == "2.0.0")).deadline == deadline

      assert Enum.find(view.versions, &(&1.version == "1.0.0")) |> Map.has_key?(:deadline) ==
               false

      assert %{tracking: %{deadline: ^deadline, behind: [%{actor: "luis", due: ^deadline}]}} =
               get!(w, "marta")
    end

    test "SK27 a deadline on an optional or recommended skill is refused and the version stays pending" do
      w = world()

      for {level, minor} <- [{nil, 1}, {:optional, 2}, {:recommended, 3}] do
        r = publish!(w, "1.#{minor}.0", @zip1)
        extra = Map.put(if(level, do: %{level: level}, else: %{}), :deadline, tomorrow(w))

        assert %{ok: false, error: %{code: :deadline_not_allowed}} =
                 decide(w, [r.version_id], :approve, extra)

        assert %{state: :pending} = SkillStore.get_version(w.d.scope, r.version_id)
      end
    end

    test "SK27 a deadline in the past, or that is not a date, is refused" do
      w = world()
      r = publish!(w, "1.0.0", @zip1)

      for bad <- ["2020-01-01", "tomorrow", 5] do
        assert %{ok: false, error: %{code: :invalid_deadline}} =
                 decide(w, [r.version_id], :approve, %{level: :required, deadline: bad})
      end

      assert %{state: :pending} = SkillStore.get_version(w.d.scope, r.version_id)
    end

    test "SK27 an already required skill takes a deadline without saying the level again" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:required))
      r = publish!(w, "2.0.0", @zip2)
      assert %{ok: true} = decide(w, [r.version_id], :approve, %{deadline: tomorrow(w)})
      assert %{latest: %{deadline: %Date{}}} = get!(w, "marta")
    end

    test "SK27 the notice to the owner cites the deadline" do
      w = world()
      release!(w, "1.0.0", @zip1, Map.put(leveled(:required), :deadline, tomorrow(w)))
      Follow.run(w.d)

      assert [owner_notice] = reminders(w, "role:partner")
      assert owner_notice =~ "Deadline: #{tomorrow(w)}"
      assert [person_notice] = reminders(w, "pedro")
      assert person_notice =~ tomorrow(w)
    end

    test "SK27 the day after the deadline the owner is told once more, and nothing is blocked" do
      w = world()
      release!(w, "1.0.0", @zip1, Map.put(leveled(:required), :deadline, tomorrow(w)))
      Follow.run(w.d)
      assert [_] = reminders(w, "role:partner")

      # the clock moves two days on
      Clock.advance_days(w.env, 2)
      Follow.run(w.d)
      Follow.run(w.d)

      assert [_, passed] = reminders(w, "role:partner")
      assert passed =~ "has passed" and passed =~ "Nothing is blocked"

      # late as they are, nobody is stopped
      assert {:ok, %{status: :published}} =
               Propose.run(
                 w.d,
                 "pedro",
                 Fixture.cmd(area: "projects", text: "Se revisan los lunes")
               )

      assert {:ok, _} = Explore.run(w.d, "luis", %{mode: :popular})
      assert {:ok, %{version: "1.0.0"}} = install(w, "pedro")
    end
  end

  describe "compatibility (SK28)" do
    defp needs(extra), do: %{compatibility: extra}

    test "SK28 a version that needs what the agent does not have is not offered in list or install" do
      w = world()
      release!(w, "1.0.0", @zip1)
      release!(w, "2.0.0", @zip2, %{}, needs(%{requires: ["python3"]}))

      # an agent that declares nothing has nothing
      assert [%{latest: %{version: "1.0.0"}}] = list!(w, "luis")
      assert {:ok, %{version: "1.0.0"}} = install(w, "luis")

      declared = %{agent: %{kind: "claude-code", has: ["python3"]}}
      assert [%{latest: %{version: "2.0.0"}}] = list!(w, "ana", declared)
      assert {:ok, %{version: "2.0.0"}} = install(w, "ana", declared, @agent_b)
    end

    test "SK28 naming the version, or having only versions that do not fit, says why and gives nothing" do
      w = world()
      release!(w, "1.0.0", @zip1, %{}, needs(%{requires: ["python3"], agents: ["claude-code"]}))

      assert {:error, %{code: :no_version_available, message: message}} = install(w, "luis")
      assert message =~ "1.0.0" and message =~ "claude-code"

      assert {:error, %{code: :not_installable, message: named}} =
               install(w, "luis", %{version: "1.0.0", agent: %{kind: "muse", has: ["python3"]}})

      assert named =~ "claude-code"

      assert [%{note: note}] = list!(w, "luis")
      assert note =~ "suits this agent"
    end

    test "SK28 the kind of agent a version names is checked" do
      w = world()
      release!(w, "1.0.0", @zip1, %{}, needs(%{agents: ["claude-code"]}))

      assert {:error, %{code: :no_version_available}} =
               install(w, "luis", %{agent: %{kind: "muse"}})

      assert {:ok, %{version: "1.0.0"}} = install(w, "luis", %{agent: %{kind: "claude-code"}})
    end

    test "SK28 an agent that cannot take the new version is not behind and gets no handoff" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:required, %{people: [], roles: []}))
      # both carry v1; ana's agent says it has python3, luis's does not
      report!(w, "luis", "1.0.0", @zip1, @agent_a, %{agent: %{kind: "claude-code", has: []}})

      report!(w, "ana", "1.0.0", @zip1, @agent_b, %{
        agent: %{kind: "muse", has: ["python3"]}
      })

      v2 = publish!(w, "2.0.0", @zip2, %{compatibility: %{requires: ["python3"]}})
      assert %{ok: true} = decide(w, [v2.version_id], :approve)

      assert inbox(w, "luis") == []
      assert [_] = inbox(w, "ana", @agent_b)

      assert %{tracking: %{behind: [%{actor: "ana", agent: "muse", offered: "2.0.0"}]}} =
               get!(w, "marta")

      # what luis's agent is told when it reports again: nothing to catch up on
      assert %{behind: false} =
               report!(w, "luis", "1.0.0", @zip1, @agent_a, %{agent: %{kind: "claude-code"}})

      assert %{behind: true, offered: %{version: "2.0.0"}} =
               report!(w, "ana", "1.0.0", @zip1, @agent_b, %{agent: %{has: ["python3"]}})
    end

    test "SK28 what an agent declared is remembered for its next calls" do
      w = world()
      release!(w, "1.0.0", @zip1)
      release!(w, "2.0.0", @zip2, %{}, needs(%{requires: ["python3"]}))

      assert {:ok, %{version: "2.0.0"}} =
               install(w, "luis", %{agent: %{kind: "claude-code", has: ["python3"]}})

      # no declaration this time: the agent is the one that said it has python3
      assert [%{latest: %{version: "2.0.0"}}] = list!(w, "luis", %{}, @agent_a)
      assert %{latest: %{version: "2.0.0"}} = get!(w, "luis", %{}, @agent_a)
      # another agent of the same person, which said nothing, is not offered it
      assert [%{latest: %{version: "1.0.0"}}] = list!(w, "luis", %{}, @agent_b)
    end

    test "SK28 an install stored with no profile counts as an agent with nothing: no crash in rollout, list or tracking" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:required, %{people: [], roles: []}))
      report!(w, "luis", "1.0.0", @zip1, @agent_a)

      # a record that comes back with `profile: nil`
      [inst] = SkillStore.installs(w.d.scope, get!(w, "marta").id)

      Tejente.Knowledge.Test.InMemory.Env.update_db(
        Fixture.tx(w.d),
        &%{
          &1
          | skill_installs:
              Tejente.Knowledge.Test.InMemory.OMap.put(&1.skill_installs, inst.id, %{
                inst
                | profile: nil
              })
        }
      )

      v2 = publish!(w, "2.0.0", @zip2, %{compatibility: %{requires: ["python3"]}})
      assert %{ok: true} = decide(w, [v2.version_id], :approve)
      assert inbox(w, "luis") == []
      assert %{tracking: %{behind: []}} = get!(w, "marta")
      assert [%{latest: %{version: "1.0.0"}}] = list!(w, "luis", %{}, @agent_a)
    end

    test "SK28 a bad declaration is refused" do
      w = world()
      release!(w, "1.0.0", @zip1)

      assert {:error, %{code: :invalid_input}} = install(w, "luis", %{agent: %{has: "bash"}})

      assert {:error, %{code: :invalid_input}} =
               Publish.run(w.d, "pedro", %{
                 request_id: req(),
                 area: "projects",
                 name: "review-plans",
                 version: "3.0.0",
                 file: file("x"),
                 confirm: true,
                 compatibility: %{requires: [""]}
               })
    end
  end

  describe "the panel (SK29)" do
    test "SK29 who decides sees the versions, who carries them, who is late with its deadline and what waits" do
      w = world()
      release!(w, "1.0.0", @zip1)
      deadline = tomorrow(w)
      release!(w, "2.0.0", @zip2, Map.put(leveled(:required), :deadline, deadline))
      report!(w, "luis", "1.0.0", @zip1, @agent_a)
      report!(w, "ana", "2.0.0", @zip2, @agent_b)
      pending = publish!(w, "3.0.0", "PK-three")

      assert {:ok, panel} = Panel.run(w.d, "marta")
      assert [%{name: "review-plans", detail: true} = row] = panel.skills
      d = Date.from_iso8601!(deadline)

      assert %{
               level: :required,
               latest: %{version: "2.0.0", deadline: ^d},
               deadline: ^d,
               overdue: false
             } = row

      assert [
               %{version: "2.0.0", agents: [%{actor: "ana", agent: "muse"}]},
               %{version: "1.0.0", agents: [%{actor: "luis", agent: "claude-code"}]}
             ] = row.carriers

      assert [%{actor: "luis", version: "1.0.0", offered: "2.0.0", due: ^d, overdue: false}] =
               row.behind

      assert Enum.sort(row.missing) == ["pedro", "rosa"]
      assert [%{version: "3.0.0", state: :pending, area: "projects", id: id}] = row.pending
      assert id == pending.version_id
      assert [%{id: ^id}] = panel.pending
      assert panel.archived == []
    end

    test "SK29 the deadline is overdue the day after, and an archived skill moves to the archived list" do
      w = world()
      release!(w, "1.0.0", @zip1, Map.put(leveled(:required), :deadline, tomorrow(w)))
      report!(w, "luis", "1.0.0", @zip1)
      v2 = publish!(w, "2.0.0", @zip2)
      assert %{ok: true} = decide(w, [v2.version_id], :approve, %{deadline: tomorrow(w)})
      Clock.advance_days(w.env, 2)

      assert {:ok, %{skills: [%{overdue: true, behind: [%{overdue: true}]}]}} =
               Panel.run(w.d, "marta")

      archive(w, "marta", %{reason: "replaced"})
      assert {:ok, %{skills: [], archived: [row]}} = Panel.run(w.d, "marta")

      assert %{name: "review-plans", archived_by: "marta", archive_reason: "replaced", behind: []} =
               row
    end

    test "SK29 whoever cannot decide sees the catalog: no people, no pending versions, no archived skills" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:required, %{people: [], roles: []}))
      report!(w, "luis", "1.0.0", @zip1)
      publish!(w, "2.0.0", @zip2)

      assert {:ok, panel} = Panel.run(w.d, "pedro")

      assert [
               %{
                 name: "review-plans",
                 detail: false,
                 latest: %{version: "1.0.0"},
                 level: :required
               } = row
             ] =
               panel.skills

      assert row.carriers == [] and row.behind == [] and row.missing == [] and row.pending == []
      assert panel.pending == [] and panel.archived == []
      refute inspect(panel) =~ "luis"
      refute inspect(panel) =~ "2.0.0"

      archive(w, "marta")
      assert {:ok, %{skills: [], archived: []}} = Panel.run(w.d, "pedro")
    end

    test "SK29 a skill of an area the actor does not see is not in the panel, for anyone" do
      w = world()
      r = publish!(w, "1.0.0", @zip1, %{area: "secret", name: "secret-plans", as: "marta"})
      assert %{ok: true} = decide(w, [r.version_id], :approve)

      assert {:ok, %{skills: [%{name: "secret-plans"}]}} = Panel.run(w.d, "marta")
      assert {:ok, %{skills: [], pending: [], archived: []}} = Panel.run(w.d, "luis")
      assert {:ok, %{skills: []}} = Panel.run(w.d, "pedro")
    end

    test "SK29 who publishes sees their skill in the panel only once somebody may install it" do
      w = world()
      publish!(w, "1.0.0", @zip1)
      assert {:ok, %{skills: []}} = Panel.run(w.d, "pedro")
      assert {:ok, %{skills: [%{detail: true}], pending: [_]}} = Panel.run(w.d, "marta")
    end
  end

  describe "nothing is blocked for lacking a skill (SK31)" do
    test "SK31 an archived required skill, and a required one past its deadline, block no action" do
      w = world()

      release!(
        w,
        "1.0.0",
        @zip1,
        Map.put(leveled(:required, %{people: [], roles: []}), :deadline, tomorrow(w))
      )

      Clock.advance_days(w.env, 3)
      Follow.run(w.d)
      archive(w, "marta")

      assert {:ok, %{status: :published}} =
               Propose.run(
                 w.d,
                 "pedro",
                 Fixture.cmd(area: "projects", text: "Los planos van en PDF")
               )

      assert {:ok, _} = Explore.run(w.d, "luis", %{mode: :popular})

      assert {:ok, %{handoff_id: _}} =
               Send.run(
                 w.d,
                 "luis",
                 %{request_id: req(), to: "pedro", area: "projects", text: "hola"},
                 %{key: "web"}
               )

      reactivate(w, "marta")
      assert {:ok, _} = Explore.run(w.d, "pedro", %{mode: :popular})
      assert {:ok, %{skills: [_]}} = List.run(w.d, "pedro", %{})
    end
  end
end
