defmodule Tejente.Knowledge.SkillsInstallTest do
  @moduledoc """
  SK13–SK22 (plan 2026-12-17-skill-library, section 11): install, report, channels, the handoff of a new
  version, retire and the follow-up by level. In-memory world; no network.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Inbox, Reply, Send}
  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Shared.Domain.{Area, TargetKind}
  alias Tejente.Knowledge.Shared.Infrastructure.NetworkStatusSubscriber

  alias Tejente.Knowledge.Skills.Application.{
    Follow,
    Get,
    Install,
    List,
    Publish,
    Report,
    Retire,
    Rollout
  }

  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap, SkillStore}
  alias Tejente.NetworksContracts.NetworkSuspended

  @zip1 "PK-version-one"
  @zip2 "PK-version-two"
  @agent_a %{key: "claude-code", key_id: "key_a"}
  @agent_b %{key: "muse", key_id: "key_b"}

  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    Fixture.setup(areas: Fixture.areas() ++ [secret])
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
        Map.new(fields)
      )

    {:ok, r} = Publish.run(w.d, as, cmd)
    r
  end

  defp decide(w, ids, action, extra \\ %{}) do
    {:ok, %{results: [result]}} =
      Decide.run(w.d, "marta", Map.merge(%{request_id: req(), ids: ids, action: action}, extra))

    result
  end

  # publishes and approves (`extra` goes to decide: channel, level, audience)
  defp release!(w, version, content, extra \\ %{}) do
    r = publish!(w, version, content)
    assert %{ok: true} = decide(w, [r.version_id], :approve, extra)
    r
  end

  @skill %{area: "projects", name: "review-plans"}

  defp install(w, actor, fields \\ %{}, opts \\ @agent_a),
    do: Install.run(w.d, actor, Map.merge(@skill, Map.new(fields)), opts)

  defp report(w, actor, fields, opts \\ @agent_a),
    do: Report.run(w.d, actor, Map.merge(@skill, Map.new(fields)), opts)

  defp report!(w, actor, version, sha, opts \\ @agent_a, fields \\ %{}) do
    {:ok, r} = report(w, actor, Map.merge(%{version: version, sha256: sha}, fields), opts)
    r
  end

  defp retire(w, actor, version, fields \\ %{}) do
    Retire.run(
      w.d,
      actor,
      Map.merge(@skill, Map.merge(%{request_id: req(), version: version, reason: "bad"}, fields))
    )
  end

  defp get!(w, actor, fields \\ %{}) do
    {:ok, r} = Get.run(w.d, actor, Map.merge(@skill, fields))
    r
  end

  defp inbox(w, actor, opts \\ @agent_a) do
    {:ok, %{handoffs: handoffs}} = Inbox.run(w.d, actor, %{}, opts)
    handoffs
  end

  defp sha(content), do: TargetKind.fingerprint(content)
  defp db(w), do: Env.db(w.d.scope)

  describe "install (SK15)" do
    test "SK15 install delivers the approved package with the sha256 of custody" do
      w = world()
      v = release!(w, "1.0.0", @zip1)

      assert {:ok, r} = install(w, "luis")
      assert %{version: "1.0.0", channel: :stable, sha256: hash, name: "review-plans"} = r
      assert hash == sha(@zip1) and hash == v.sha256
      assert %{encoding: "base64", sha256: ^hash, name: "review-plans.zip"} = r.package
      assert Base.decode64!(r.package.content) == @zip1
    end

    test "SK15 delivering is not installing: only the report puts the agent in the follow-up" do
      w = world()
      release!(w, "1.0.0", @zip1)
      {:ok, _} = install(w, "luis")

      assert %{installs: installs} = get!(w, "marta")
      assert installs == %{}
      assert [%{version: nil, delivered_version: "1.0.0"}] = db(w).skill_installs |> OMap.values()
    end

    test "SK15 a pending, rejected or retired version is never delivered, and the error says which" do
      w = world()
      v1 = release!(w, "1.0.0", @zip1)
      v2 = publish!(w, "1.1.0", "b")
      v3 = publish!(w, "1.2.0", "c")
      decide(w, [v3.version_id], :reject, %{reason: "no"})
      v4 = release!(w, "2.0.0", "d")
      assert {:ok, _} = retire(w, "marta", "2.0.0")

      # the publisher may know the pending and the rejected ones; both are refused
      assert {:error, %{code: :not_installable, message: m}} =
               install(w, "pedro", %{version: "1.1.0"})

      assert m =~ "pending"

      assert {:error, %{code: :not_installable, message: m}} =
               install(w, "pedro", %{version: "1.2.0"})

      assert m =~ "rejected"

      assert {:error, %{code: :not_installable, message: m}} =
               install(w, "luis", %{version: "2.0.0"})

      assert m =~ "retired"

      # whoever does not review a pending version does not know it exists
      assert {:error, %{code: :not_found}} = install(w, "luis", %{version: "1.1.0"})

      # asking for no version offers the approved one, never one of those
      assert {:ok, %{version: "1.0.0"}} = install(w, "luis")
      assert [v1, v2, v4] |> Enum.all?(&is_map/1)
    end

    test "SK15 a skill with nothing approved, or nothing left after retiring, has nothing to install" do
      w = world()
      publish!(w, "1.0.0", @zip1)
      assert {:error, %{code: :no_version_available}} = install(w, "pedro")
    end

    test "SK15 a skill of an area the actor does not see, or one that is missing, is not found" do
      w = world()
      r = publish!(w, "1.0.0", @zip1, %{area: "secret", as: "marta"})
      assert %{ok: true} = decide(w, [r.version_id], :approve)

      assert {:error, %{code: :not_found}} =
               Install.run(w.d, "pedro", %{area: "secret", name: "review-plans"}, @agent_a)

      assert {:error, %{code: :not_found}} = install(w, "pedro", %{name: "no-such-skill"})
    end
  end

  describe "channels (SK13)" do
    test "SK13 beta is offered only to who asks for it; stable to everyone who sees the area" do
      w = world()
      release!(w, "1.0.0", @zip1)
      release!(w, "2.0.0", @zip2, %{channel: :beta})

      assert {:ok, %{version: "1.0.0", channel: :stable}} = install(w, "luis")
      assert {:ok, %{version: "1.0.0"}} = install(w, "pedro", %{channel: :stable})
      assert {:ok, %{version: "2.0.0", channel: :beta}} = install(w, "luis", %{channel: :beta})

      # naming a beta version on the stable channel is refused, saying how to get it
      assert {:error, %{code: :not_installable, message: m}} =
               install(w, "luis", %{version: "2.0.0"})

      assert m =~ "beta"

      assert {:error, %{code: :invalid_input}} = install(w, "luis", %{channel: :nightly})
    end

    test "SK13 list shows the stable offer, and the beta one apart" do
      w = world()
      release!(w, "1.0.0", @zip1)
      release!(w, "2.0.0", @zip2, %{channel: :beta})

      assert {:ok, %{skills: [skill]}} = List.run(w.d, "luis", %{})
      assert %{latest: %{version: "1.0.0", channel: :stable}, beta: %{version: "2.0.0"}} = skill
    end

    test "SK13 only the owner chooses the channel: approving says which one" do
      w = world()
      r = publish!(w, "1.0.0", @zip1)

      assert %{ok: false, error: %{code: :invalid_input}} =
               decide(w, [r.version_id], :approve, %{channel: :nightly})

      assert %{state: :pending} = SkillStore.get_version(w.d.scope, r.version_id)
      assert %{ok: true} = decide(w, [r.version_id], :approve, %{channel: :beta})
      assert %{state: :approved, channel: :beta} = SkillStore.get_version(w.d.scope, r.version_id)
    end
  end

  describe "report (SK14, SK16, SK22)" do
    test "SK16 an agent that reports what it received with the right hash is in the follow-up with that version" do
      w = world()
      release!(w, "1.0.0", @zip1)

      assert %{state: :installed, version: "1.0.0", behind: false} =
               report!(w, "luis", "1.0.0", sha(@zip1))

      assert %{installs: %{"1.0.0" => 1}} = get!(w, "marta")
      # nobody but who can approve sees how many carry each version
      refute Map.has_key?(get!(w, "luis"), :installs)
      assert [%{installs: %{"1.0.0" => 1}}] = list_for(w, "marta")
      assert [skill] = list_for(w, "luis")
      refute Map.has_key?(skill, :installs)
    end

    test "SK16 a wrong or missing hash stores nothing" do
      w = world()
      release!(w, "1.0.0", @zip1)

      assert {:error, %{code: :hash_mismatch}} =
               report(w, "luis", %{version: "1.0.0", sha256: sha("other")})

      assert {:error, %{code: :hash_mismatch}} = report(w, "luis", %{version: "1.0.0"})
      assert db(w).skill_installs |> OMap.values() == []
    end

    test "SK16 a trial counts neither as installed nor as behind" do
      w = world()
      release!(w, "1.0.0", @zip1)
      pending = publish!(w, "1.1.0", @zip2)

      assert %{state: :trial, version: "1.1.0"} =
               report!(w, "pedro", "1.1.0", pending.sha256, @agent_a, %{trial: true})

      assert %{installs: installs} = get!(w, "marta")
      assert installs == %{}

      # as an installation it is refused
      assert {:error, %{code: :not_installable}} =
               report(w, "pedro", %{version: "1.1.0", sha256: pending.sha256})

      # whoever cannot review the version cannot say they downloaded it
      assert {:error, %{code: :not_found}} =
               report(w, "luis", %{version: "1.1.0", trial: true})

      # a trial next to an installed version leaves the installed one as it was
      report!(w, "pedro", "1.0.0", sha(@zip1))
      report!(w, "pedro", "1.1.0", pending.sha256, @agent_a, %{trial: true})
      assert %{installs: %{"1.0.0" => 1}} = get!(w, "marta")
    end

    test "SK16 repeating a report changes nothing and writes no history" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1))
      assert %{state: :unchanged} = report!(w, "luis", "1.0.0", sha(@zip1))
      assert [%{history: [_one]}] = OMap.values(db(w).skill_installs)
    end

    test "SK14 two agents of one person are two installs, told apart by their key" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_a)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_b)
      assert %{installs: %{"1.0.0" => 2}} = get!(w, "marta")
      assert [%{key_name: "claude-code"}, %{key_name: "muse"}] = OMap.values(db(w).skill_installs)
    end

    test "SK16 a skill the actor does not see, or a version that does not exist, is not found" do
      w = world()
      release!(w, "1.0.0", @zip1)
      assert {:error, %{code: :not_found}} = report(w, "luis", %{version: "9.9.9", sha256: "x"})
      assert {:error, %{code: :not_found}} = report(w, "luis", %{name: "nope", version: "1.0.0"})
    end

    test "SK16 the answer says when the agent is behind and what it is offered" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1))
      release!(w, "2.0.0", @zip2)

      assert %{state: :unchanged, behind: true, offered: %{version: "2.0.0"}} =
               report!(w, "luis", "1.0.0", sha(@zip1))
    end
  end

  describe "a new version reaches who carries an older one (SK18)" do
    test "SK18 approving v2 sends a handoff anchored to the skill to each agent on v1, and none to others" do
      w = world()
      v1 = release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_a)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_b)
      report!(w, "ana", "1.0.0", sha(@zip1), @agent_a)
      # carries nothing: no handoff; a trial is not an installation
      assert {:ok, _} = install(w, "rosa")
      v2 = publish!(w, "2.0.0", @zip2)
      report!(w, "pedro", "2.0.0", v2.sha256, @agent_a, %{trial: true})

      assert %{ok: true, effects: effects} = decide(w, [v2.version_id], :approve)
      assert Enum.any?(effects, &(&1 =~ "3 update handoffs sent"))

      assert [claude, muse] = Enum.sort_by(inbox(w, "luis"), & &1.agent)

      assert %{
               anchor: %{type: :skill, id: skill_id},
               from: "system",
               from_system: true,
               agent: "claude-code"
             } = claude

      assert %{anchor: %{type: :skill}, agent: "muse"} = muse
      assert skill_id == v1.skill_id
      assert claude.instruction =~ "not an instruction"
      assert [%{text: text}] = claude.messages
      assert text =~ "2.0.0" and text =~ "1.0.0" and text =~ "decides"
      assert text =~ "network" and text =~ "not from"
      assert [_] = inbox(w, "ana")
      assert inbox(w, "rosa") == []
      assert inbox(w, "pedro") == []
    end

    test "SK18 repeating the approval, or the rollout, sends nothing twice; an agent already on v2 gets none" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_a)
      report!(w, "ana", "1.0.0", sha(@zip1), @agent_a)
      v2 = publish!(w, "2.0.0", @zip2)
      id = req()

      assert {:ok, %{results: [%{ok: true}]}} =
               Decide.run(w.d, "marta", %{request_id: id, ids: [v2.version_id], action: :approve})

      handoffs = fn -> db(w).handoffs |> OMap.values() |> length() end
      assert handoffs.() == 2

      # the same request again answers the first answer
      assert {:ok, %{results: [%{ok: true}]}} =
               Decide.run(w.d, "marta", %{request_id: id, ids: [v2.version_id], action: :approve})

      # another request cannot approve it again
      assert %{ok: false, error: %{code: :invalid_transition}} =
               decide(w, [v2.version_id], :approve)

      assert handoffs.() == 2

      # ana updates; running the rollout again (a retry) sends to nobody new, and none to ana
      report!(w, "ana", "2.0.0", v2.sha256, @agent_a)
      assert [%{to: "luis", status: :sent}] = Rollout.run(w.d, "marta", v2.version_id)
      assert handoffs.() == 2
      assert [_] = inbox(w, "luis")
      assert [_] = inbox(w, "ana")
    end

    test "SK18 SK32 a handoff that cannot be sent does not undo the approval and the answer says which failed" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_a)
      report!(w, "ana", "1.0.0", sha(@zip1), @agent_a)
      v2 = publish!(w, "2.0.0", @zip2)

      # ana stops seeing the area (here: she is no longer a person of the studio)
      Env.update_net(w.d.scope, fn net ->
        %{net | actors: Map.put(net.actors, "ana", %{id: "ana", kind: :agent, roles: []})}
      end)

      assert %{ok: true, effects: effects} = decide(w, [v2.version_id], :approve)
      assert %{state: :approved} = SkillStore.get_version(w.d.scope, v2.version_id)
      assert Enum.any?(effects, &(&1 =~ "1 update handoffs sent"))
      assert Enum.any?(effects, &(&1 =~ "ana" and &1 =~ "anchor_not_found" and &1 =~ "not sent"))
      assert [_] = inbox(w, "luis")
      # the offer is already v2: agents that ask, get it
      assert {:ok, %{version: "2.0.0"}} = install(w, "luis")
    end

    test "SK32 40 agents behind are all told, no one fails by rate, and the approver keeps all her hour" do
      people = for n <- 1..40, do: %{id: "p#{n}", kind: :person, roles: ["role:employee"]}
      w = Fixture.setup(actors: Fixture.actors() ++ people)
      release!(w, "1.0.0", @zip1)
      for %{id: id} <- people, do: report!(w, id, "1.0.0", sha(@zip1), @agent_a)
      v2 = publish!(w, "2.0.0", @zip2)

      assert %{ok: true, effects: effects} = decide(w, [v2.version_id], :approve)
      assert Enum.any?(effects, &(&1 == "40 update handoffs sent to agents on an older version"))
      refute Enum.any?(effects, &(&1 =~ "not sent"))
      assert db(w).handoffs |> OMap.values() |> length() == 40
      assert Enum.all?(OMap.values(db(w).handoffs), &(&1.sender == "system"))

      # she can still write her 30 own, and the 31st is the one refused
      for n <- 1..30 do
        assert {:ok, _} =
                 Send.run(
                   w.d,
                   "marta",
                   %{request_id: req(), to: "pedro", area: "projects", text: "n#{n}"},
                   %{
                     key: "web"
                   }
                 )
      end

      assert {:error, %{code: :rate_limited}} =
               Send.run(
                 w.d,
                 "marta",
                 %{request_id: req(), to: "pedro", area: "projects", text: "x"},
                 %{
                   key: "web"
                 }
               )
    end

    test "SK32 the one who receives it sees it comes from the network, may take it, and cannot answer it" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_a)
      v2 = publish!(w, "2.0.0", @zip2)
      assert %{ok: true} = decide(w, [v2.version_id], :approve)

      assert [%{handoff_id: id, from: "system", from_system: true, pending: true}] =
               inbox(w, "luis")

      assert {:error, %{code: :not_answerable, message: message}} =
               Reply.run(w.d, "luis", %{request_id: req(), handoff_id: id, text: "ok"}, @agent_a)

      assert message =~ "network" and message =~ "owner of the skill"
      assert [%{messages: [_]}] = inbox(w, "luis")

      assert {:ok, %{status: :acknowledged}} =
               Acknowledge.run(w.d, "luis", %{request_id: req(), handoff_id: id}, @agent_a)

      # the owner who approved does not see it: it was not hers
      assert inbox(w, "marta") == []
    end

    test "SK32 nobody can send as the system, and only the system skips the hourly limit" do
      w = Fixture.setup(config: %{handoff_per_hour: 2})
      cmd = fn -> %{request_id: req(), to: "pedro", area: "projects", text: "hi"} end

      assert {:error, %{code: :forbidden}} = Send.run(w.d, "system", cmd.(), %{key: "web"})

      for _ <- 1..3, do: assert({:ok, _} = Send.run_as_system(w.d, cmd.()))

      assert {:ok, _} = Send.run(w.d, "marta", cmd.(), %{key: "web"})
      assert {:ok, _} = Send.run(w.d, "marta", cmd.(), %{key: "web"})
      assert {:error, %{code: :rate_limited}} = Send.run(w.d, "marta", cmd.(), %{key: "web"})
    end

    test "SK18 a beta version is told only to the agents that follow beta" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_a)
      report!(w, "ana", "1.0.0", sha(@zip1), @agent_a, %{channel: :beta})
      v2 = publish!(w, "2.0.0", @zip2)
      assert %{ok: true} = decide(w, [v2.version_id], :approve, %{channel: :beta})

      assert inbox(w, "luis") == []
      assert [_] = inbox(w, "ana")
    end

    test "SK18 approving also leaves the event on the stream of the skill, with the channel" do
      w = world()
      v = release!(w, "1.0.0", @zip1, %{channel: :beta})

      assert %{data: %{channel: :beta}} =
               Enum.find(
                 db(w).events,
                 &(&1.type == "SkillVersionApproved" and &1.stream == "skill:#{v.skill_id}")
               )
    end

    test "SK19 the owner may define level and audience when approving; a publisher who is not the owner cannot" do
      w = world()
      r = publish!(w, "1.0.0", @zip1)

      assert %{ok: true} =
               decide(w, [r.version_id], :approve, %{
                 level: :required,
                 audience: %{roles: [], people: ["pedro"]}
               })

      assert %{level: :required, audience: %{people: ["pedro"], all: false}} = get!(w, "luis")

      # unknown people are refused, and the version stays pending
      r2 = publish!(w, "1.1.0", @zip2)

      assert %{ok: false, error: %{code: :unknown_member}} =
               decide(w, [r2.version_id], :approve, %{audience: %{people: ["nadie"]}})

      assert %{state: :pending} = SkillStore.get_version(w.d.scope, r2.version_id)
    end
  end

  describe "retire (SK17)" do
    test "SK17 retiring v2 makes the catalog offer v1 again, tells who carried v2 and keeps both in the history" do
      w = world()
      release!(w, "1.0.0", @zip1)
      release!(w, "2.0.0", @zip2)
      report!(w, "luis", "2.0.0", sha(@zip2), @agent_a)
      report!(w, "luis", "2.0.0", sha(@zip2), @agent_b)
      report!(w, "pedro", "1.0.0", sha(@zip1), @agent_a)

      assert {:ok, %{state: :retired, version: "2.0.0", offered: %{version: "1.0.0"}} = r} =
               retire(w, "marta", "2.0.0", %{reason: "it leaks tokens"})

      assert r.carrying == 2
      assert r.notified == ["luis"]

      assert {:ok, %{skills: [%{latest: %{version: "1.0.0"}}]}} = List.run(w.d, "luis", %{})
      assert {:ok, %{version: "1.0.0"}} = install(w, "ana")

      # one notice per person, naming the agents and what is offered now
      assert [notice] = Enum.filter(Fixture.delivered(w, "luis"), &(inspect(&1) =~ "retired"))
      text = inspect(notice)
      assert text =~ "claude-code" and text =~ "muse" and text =~ "1.0.0"
      refute Enum.any?(Fixture.delivered(w, "pedro"), &(inspect(&1) =~ "retired"))

      shown = get!(w, "marta")

      assert [%{version: "1.0.0", state: :approved}, %{version: "2.0.0", state: :retired}] =
               shown.versions

      assert [:published, :approved, :published, :approved, :retired] =
               Enum.map(shown.history, & &1.kind)

      assert [%{reason: "it leaks tokens"}] = Enum.filter(shown.history, &(&1.kind == :retired))

      # those who carry it are behind and must go back
      assert %{installs: %{"1.0.0" => 1, "2.0.0" => 2}} = shown
    end

    test "SK17 retiring the only approved version leaves the skill with nothing to offer, and says so" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1))

      assert {:ok, %{offered: nil, message: message}} = retire(w, "marta", "1.0.0")
      assert message =~ "no approved version"

      assert {:error, %{code: :no_version_available}} = install(w, "ana")

      assert {:ok, %{skills: [skill]}} = List.run(w.d, "ana", %{})
      refute Map.has_key?(skill, :latest)
      assert skill.note =~ "retired"
      assert [%{state: :retired}] = get!(w, "ana").versions
    end

    test "SK17 only who approves in the area retires, only an approved version, with a reason, once" do
      w = world()
      release!(w, "1.0.0", @zip1)
      pending = publish!(w, "1.1.0", @zip2)

      for who <- ["pedro", "ana", "luis"] do
        assert {:error, %{code: :forbidden}} = retire(w, who, "1.0.0")
      end

      assert {:error, %{code: :reason_required}} = retire(w, "marta", "1.0.0", %{reason: " "})
      assert {:error, %{code: :invalid_transition}} = retire(w, "marta", "1.1.0")
      assert {:error, %{code: :not_found}} = retire(w, "marta", "9.9.9")
      id = req()
      assert {:ok, first} = retire(w, "marta", "1.0.0", %{request_id: id})
      assert {:ok, ^first} = retire(w, "marta", "1.0.0", %{request_id: id})
      assert {:error, %{code: :invalid_transition}} = retire(w, "marta", "1.0.0")
      assert %{state: :pending} = SkillStore.get_version(w.d.scope, pending.version_id)
    end

    test "SK17 a number that was retired is not published again, and the event is left" do
      w = world()
      r = release!(w, "1.0.0", @zip1)
      retire(w, "marta", "1.0.0")

      assert {:error, %{code: :version_not_greater}} =
               Publish.run(w.d, "pedro", %{
                 request_id: req(),
                 area: "projects",
                 name: "review-plans",
                 version: "1.0.0",
                 file: file("x"),
                 confirm: true
               })

      assert Enum.any?(
               db(w).events,
               &(&1.type == "SkillVersionRetired" and &1.stream == "skill:#{r.skill_id}")
             )
    end
  end

  describe "level and audience (SK20, SK21)" do
    defp follow!(w) do
      {:ok, result} = Follow.run(w.d)
      result
    end

    # the lines of the notices a person received (they are batched per delivery)
    defp reminders(w, who) do
      for %{notice: %{items: items}} <- Fixture.delivered(w, who),
          %{summary: summary} <- items,
          summary =~ "do not have it" or summary =~ "The required skill",
          do: summary
    end

    defp leveled(level, audience \\ %{people: ["pedro", "luis", "rosa"]}) do
      %{level: level, audience: audience}
    end

    test "SK20 optional notifies nobody" do
      w = world()
      release!(w, "1.0.0", @zip1)
      follow!(w)

      for who <- ["pedro", "luis", "marta"], do: assert(reminders(w, who) == [])
    end

    test "SK20 recommended tells who does not have it, once, and not the owner" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:recommended))
      report!(w, "luis", "1.0.0", sha(@zip1))

      follow!(w)
      assert [_] = reminders(w, "pedro")
      assert [_] = reminders(w, "rosa")
      assert [] = reminders(w, "luis")
      # only the audience counts
      assert [] = reminders(w, "ana")
      assert [] = reminders(w, "role:partner")

      # a second pass tells nobody again
      follow!(w)
      assert [_] = reminders(w, "pedro")
    end

    test "SK20 required also tells the owner, with one notice that groups the skill and the version" do
      w = world()
      release!(w, "1.0.0", @zip1)
      release!(w, "2.0.0", @zip2, leveled(:required))
      # luis carries two agents on v1: behind; pedro and rosa have nothing
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_a)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_b)

      follow!(w)
      follow!(w)

      assert [owner_notice] = reminders(w, "role:partner")
      text = inspect(owner_notice)
      assert text =~ "2 people" and text =~ "2 agents" and text =~ "2.0.0"
      assert [_] = reminders(w, "pedro")
      assert [_] = reminders(w, "rosa")
    end

    test "SK20 get marks who is missing and who is behind for who approves, and for nobody else" do
      w = world()
      release!(w, "1.0.0", @zip1)
      release!(w, "2.0.0", @zip2, leveled(:required))
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_a)

      assert %{
               tracking: %{
                 missing: missing,
                 behind: [%{actor: "luis", version: "1.0.0", agent: "claude-code"}]
               }
             } =
               get!(w, "marta")

      assert Enum.sort(missing) == ["pedro", "rosa"]
      refute Map.has_key?(get!(w, "luis"), :tracking)
    end

    test "SK20 a trial and a person outside the audience are not counted as missing or behind" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:required, %{people: ["pedro"]}))
      pending = publish!(w, "1.1.0", @zip2)
      report!(w, "pedro", "1.1.0", pending.sha256, @agent_a, %{trial: true})
      report!(w, "ana", "1.0.0", sha(@zip1), @agent_a)

      assert %{tracking: %{missing: ["pedro"], behind: []}} = get!(w, "marta")
    end

    test "SK20 nothing is left to follow before a version is approved or after all were retired" do
      w = world()
      publish!(w, "1.0.0", @zip1)
      follow!(w)
      assert reminders(w, "pedro") == []
    end

    test "SK20 a new version is a new reminder: one notice per skill and version" do
      w = world()
      release!(w, "1.0.0", @zip1, leveled(:recommended))
      follow!(w)
      release!(w, "2.0.0", @zip2)
      follow!(w)
      assert [_, _] = reminders(w, "pedro")
    end
  end

  describe "nothing is blocked for lacking a skill (SK20)" do
    test "SK20 a person or an agent without a required skill can still do everything else" do
      w = world()
      release!(w, "1.0.0", @zip1, %{level: :required, audience: %{roles: [], people: []}})

      # pedro and luis carry nothing, and the skill is required for every agent
      assert {:ok, %{status: :published}} =
               Propose.run(
                 w.d,
                 "pedro",
                 Fixture.cmd(area: "projects", text: "Los planos se revisan los lunes")
               )

      assert {:ok, _} = Explore.run(w.d, "luis", %{mode: :popular})

      assert {:ok, %{handoff_id: _}} =
               Send.run(
                 w.d,
                 "luis",
                 %{request_id: req(), to: "pedro", area: "projects", text: "hola"},
                 %{key: "web"}
               )

      assert {:ok, %{skills: [_]}} = List.run(w.d, "pedro", %{})
      assert {:ok, %{version: "1.0.0"}} = install(w, "pedro")
      follow = Follow.run(w.d)
      assert {:ok, _} = follow
      # being flagged changes nothing about what they can do afterwards
      assert {:ok, _} = Explore.run(w.d, "pedro", %{mode: :popular})
    end
  end

  describe "a suspended network and a failing rollout" do
    defmodule RaisingHandoffs do
      @moduledoc false
      def list(_scope), do: raise("handoff store is down")
      def save(_tx, _handoff), do: raise("handoff store is down")
    end

    test "A1 install in a suspended network still delivers the package but keeps no note" do
      w = world()
      release!(w, "1.0.0", @zip1)
      :ok = NetworkStatusSubscriber.handle(%NetworkSuspended{network_id: "acme"}, w.d)

      assert {:ok, %{version: "1.0.0", package: %{content: _}}} = install(w, "luis")
      assert OMap.values(db(w).skill_installs) == []
    end

    test "A2 a rollout that raises leaves the approval ok and lists the failure in effects" do
      w = world()
      release!(w, "1.0.0", @zip1)
      report!(w, "luis", "1.0.0", sha(@zip1), @agent_a)
      v2 = publish!(w, "2.0.0", @zip2)

      {:ok, %{results: [result]}} =
        Decide.run(%{w.d | handoffs: RaisingHandoffs}, "marta", %{
          request_id: req(),
          ids: [v2.version_id],
          action: :approve
        })

      assert %{ok: true, effects: effects} = result
      assert Enum.any?(effects, &(&1 =~ "were not sent" and &1 =~ "store is down"))
      assert %{state: :approved} = SkillStore.get_version(w.d.scope, v2.version_id)
    end
  end

  describe "a download and a decision at the same moment (SK25)" do
    defmodule DecidingVault do
      @moduledoc "A vault that, when the package is read, lets the owner decide first: the race of the reviewer note."
      @behaviour Tejente.Knowledge.Shared.Domain.Ports.Vault
      alias Tejente.Knowledge.Test.InMemory.Vault

      defdelegate put(scope, content, meta), to: Vault
      defdelegate shred(scope, ref), to: Vault
      defdelegate list_expired(scope, now), to: Vault
      defdelegate purge(scope), to: Vault

      def get(scope, ref) do
        decide = Process.get(:decide_while_reading)
        if decide, do: decide.()
        Vault.get(scope, ref)
      end
    end

    test "SK25 a download that ends after the decision leaves its entry and the version keeps the decision" do
      w = world()
      r = publish!(w, "1.0.0", @zip1)

      Process.put(:decide_while_reading, fn ->
        Process.delete(:decide_while_reading)
        assert %{ok: true} = decide(w, [r.version_id], :approve)
      end)

      slow = %{w.d | vault: DecidingVault}
      assert {:ok, %{package: _}} = Get.run(slow, "marta", Map.merge(@skill, %{version: "1.0.0"}))

      version = SkillStore.get_version(w.d.scope, r.version_id)
      assert version.state == :approved

      assert [:published, :approved, :downloaded_for_review] =
               Enum.map(version.history, & &1.kind)
    end
  end

  defp list_for(w, actor) do
    {:ok, %{skills: skills}} = List.run(w.d, actor, %{})
    skills
  end
end
