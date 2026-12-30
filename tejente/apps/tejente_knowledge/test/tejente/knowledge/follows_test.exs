defmodule Tejente.Knowledge.FollowsTest.FinishingBetweenReads do
  @moduledoc """
  The queue and the cases as the sweep reads them, with something happening right after the first of its two
  reads, whichever it is: the hook is taken once from the process dictionary.
  """
  alias Tejente.Knowledge.Test.InMemory.{CaseStore, FollowStore}

  def then_hook(result) do
    if hook = Process.delete(__MODULE__), do: hook.()
    result
  end

  defmodule Follows do
    @moduledoc false
    alias Tejente.Knowledge.FollowsTest.FinishingBetweenReads, as: Hook

    def waiting?(reader, id), do: Hook.then_hook(FollowStore.waiting?(reader, id))

    defdelegate purge(tx, before), to: FollowStore
    defdelegate all(reader), to: FollowStore
    defdelegate remove(tx, id), to: FollowStore
    defdelegate waiting_recipients(reader, limit, since, per_hour), to: FollowStore
  end

  defmodule Cases do
    @moduledoc false
    alias Tejente.Knowledge.FollowsTest.FinishingBetweenReads, as: Hook

    def list(reader, filter), do: Hook.then_hook(CaseStore.list(reader, filter))
  end
end

defmodule Tejente.Knowledge.FollowsTest.Between do
  @moduledoc """
  The follow store of a run with a write right after the first of the two reads of a person (their
  subscriptions, what waits for them), whichever it is: the hook is taken once from the process dictionary.
  """
  alias Tejente.Knowledge.Test.InMemory.FollowStore

  def for_recipient(reader, who), do: then_hook(FollowStore.for_recipient(reader, who))
  def waiting(reader, who, limit), do: then_hook(FollowStore.waiting(reader, who, limit))

  defp then_hook(result) do
    if hook = Process.delete(__MODULE__), do: hook.()
    result
  end

  defdelegate purge(tx, before), to: FollowStore
  defdelegate all(reader), to: FollowStore
  defdelegate remove(tx, id), to: FollowStore
  defdelegate drop(tx, seqs), to: FollowStore
  defdelegate waiting?(reader, id), to: FollowStore
  defdelegate waiting_recipients(reader, limit, since, per_hour), to: FollowStore
  defdelegate mark_sent(tx, seqs, at), to: FollowStore
  defdelegate mark_tried(tx, seqs, at), to: FollowStore
  defdelegate record_mail(tx, who, at, over?), to: FollowStore
  defdelegate mails_since(reader, who, since), to: FollowStore
end

defmodule Tejente.Knowledge.FollowsTest.CountingWorkflows do
  @moduledoc "The workflow store, counting how often a workflow is read."
  alias Tejente.Knowledge.Test.InMemory.WorkflowStore

  def get(reader, id) do
    Process.put(__MODULE__, Process.get(__MODULE__, 0) + 1)
    WorkflowStore.get(reader, id)
  end

  defdelegate versions(reader, id), to: WorkflowStore
  defdelegate get_version(reader, id), to: WorkflowStore
end

defmodule Tejente.Knowledge.FollowsTest do
  # WF39–WF48 (SPRINT-125, ADR-125): a person follows a workflow by e-mail. The mailer is a double.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.{Cancel, Resume, Start, SweepLate}
  alias Tejente.Knowledge.Claims.Application.Decide

  alias Tejente.Knowledge.Follows.Application.{
    GetFollow,
    ListFollows,
    PeekStop,
    SendMails,
    Stop,
    Subscribe,
    Unsubscribe
  }

  alias Tejente.Knowledge.Follows.Application.Summary
  alias Tejente.Knowledge.Follows.Domain.{Events, Follow}
  alias Tejente.Knowledge.FollowsTest.{Between, CountingWorkflows, FinishingBetweenReads}
  alias Tejente.Knowledge.Shared.Application.{Context, Routing}
  alias Tejente.Knowledge.Shared.Domain.{Area, DomainError}
  alias Tejente.Knowledge.Subscriptions.Infrastructure.MemberRemovedSubscriber
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, FollowMailer}
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.{Archive, Propose, Revise}
  alias Tejente.NetworksContracts.MemberRemoved

  defp world(config \\ %{}) do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    Fixture.setup(areas: Fixture.areas() ++ [secret], config: config)
  end

  # analisis -> planificacion -> implementacion; blocking the last one goes back
  defp phases(people) do
    who = &Map.get(people, &1, "pedro")

    [
      %{
        name: "analisis",
        responsible: %{person: who.("analisis")},
        closes: "c",
        work_title: "Analyse {case}",
        next: "planificacion"
      },
      %{
        name: "planificacion",
        responsible: %{person: who.("planificacion")},
        closes: "c",
        work_title: "Plan {case}",
        next: "implementacion",
        expected_time: "P1D"
      },
      %{
        name: "implementacion",
        responsible: %{person: who.("implementacion")},
        closes: "c",
        work_title: "Build {case}",
        blocked_exit: "planificacion"
      }
    ]
  end

  defp workflow!(w, area \\ "projects", phases \\ nil, who \\ "pedro") do
    {:ok, created} =
      Propose.run(w.d, who, %{
        request_id: req(),
        area: area,
        name: "Delivery",
        phases: phases || phases(if area == "secret", do: all("marta"), else: %{})
      })

    decide!(w, created.version_id)
    created
  end

  defp all(who), do: Map.from_keys(~w(analisis planificacion implementacion), who)

  defp decide!(w, version_id, action \\ :approve, extra \\ %{}) do
    cmd = Map.merge(%{request_id: req(), ids: [version_id], action: action}, extra)
    {:ok, %{results: [%{ok: true}]}} = Decide.run(w.d, "marta", cmd)
  end

  defp subscribe(w, who, events, target \\ %{area: "projects"}) do
    events =
      Enum.map(events, fn
        {name, phases} -> %{event: name, phases: phases}
        name -> %{event: name}
      end)

    Subscribe.run(w.d, who, Map.merge(%{request_id: req(), events: events}, target))
  end

  defp subscribe!(w, who, events, target \\ %{area: "projects"}) do
    {:ok, result} = subscribe(w, who, events, target)
    result
  end

  defp start!(w, name \\ "Acme", area \\ "projects") do
    {:ok, started} = Start.run(w.d, "marta", %{request_id: req(), area: area, name: name})
    started
  end

  defp key(who), do: %{key: who, key_id: who, available: [who]}

  defp close!(w, id, who \\ "pedro", outcome \\ :done) do
    cmd = %{request_id: req(), id: id, outcome: outcome, reason: "Ready."}
    {:ok, result} = Works.Close.run(w.d, who, cmd, key(who))
    result.case[:next_work_id]
  end

  defp update!(w, id, fields, who \\ "pedro") do
    {:ok, result} =
      Works.Update.run(w.d, who, Map.merge(%{request_id: req(), id: id}, fields), key(who))

    result
  end

  defp block!(w, id, reason \\ "Bid ceiling.") do
    update!(w, id, %{state: :in_progress})
    update!(w, id, %{state: :blocked, reason: reason})
  end

  defp send!(w) do
    {:ok, result} = SendMails.run(w.d)
    result
  end

  # the events of every mail a person got, as {name, phase}
  defp mails(w, who) do
    for %{recipient: ^who, items: items} <- FollowMailer.sent(w.env),
        do: Enum.map(items, &{&1.name, &1[:phase]})
  end

  defp items(w, who),
    do: for(%{recipient: ^who, items: items} <- FollowMailer.sent(w.env), i <- items, do: i)

  defp later(w, hours),
    do: Env.update(w.env, &%{&1 | clock: DateTime.add(&1.clock, hours, :hour)})

  defp follows(w), do: w.d.follows.all(w.d.scope)
  defp queued(w, who), do: w.d.follows.waiting(w.d.scope, who, 100)

  defp set_actor(w, id, fields),
    do: Env.update_net(w.d.scope, &update_in(&1, [:actors, id], fn a -> Map.merge(a, fields) end))

  defp add_actor(w, actor),
    do: Env.update_net(w.d.scope, &put_in(&1, [:actors, actor.id], actor))

  defp drop_actor(w, id),
    do: Env.update_net(w.d.scope, &update_in(&1, [:actors], fn m -> Map.delete(m, id) end))

  describe "what is asked for is what is sent" do
    test "WF42 case.advanced filtered to a phase sends one mail, on reaching it" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", [{"case.advanced", ["implementacion"]}])

      %{work_id: analyse} = start!(w)
      plan = close!(w, analyse)
      assert %{sent: 0} = send!(w)
      assert mails(w, "marta") == []

      close!(w, plan)
      assert %{sent: 1, failed: 0} = send!(w)
      assert mails(w, "marta") == [[{"case.advanced", "implementacion"}]]

      assert %{sent: 0} = send!(w)
    end

    test "WF42 the filter ignores case and accents" do
      w = world()
      workflow!(w)
      %{events: [entry]} = subscribe!(w, "marta", [{"case.advanced", ["Implementación"]}])
      assert entry.phases == ["implementacion"]
    end

    test "WF44 two quick advances before a run give one mail with both, each with its phase" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.advanced"])

      %{work_id: analyse} = start!(w)
      analyse |> then(&close!(w, &1)) |> then(&close!(w, &1))
      send!(w)

      assert mails(w, "marta") == [
               [{"case.advanced", "planificacion"}, {"case.advanced", "implementacion"}]
             ]

      assert [%{previous_phase: "analisis"}, %{previous_phase: "planificacion"}] =
               items(w, "marta")
    end

    test "WF42 an event that was not asked for sends nothing" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.cancelled"])

      %{work_id: analyse} = start!(w)
      close!(w, analyse)
      send!(w)

      assert mails(w, "marta") == []
      assert queued(w, "marta") == []
    end

    test "WF43 a block arrives with its reason, also when the phase has an exit" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.blocked"])

      %{work_id: analyse} = start!(w)
      build = analyse |> then(&close!(w, &1)) |> then(&close!(w, &1))
      block!(w, build)
      send!(w)

      assert [item] = items(w, "marta")

      assert %{
               name: "case.blocked",
               phase: "implementacion",
               to: "planificacion",
               reason: "Bid ceiling.",
               actor: "pedro",
               assignees: ["pedro"],
               case: "Acme",
               workflow: "Delivery"
             } = item
    end

    test "WF43 every case and work event is queued with the values of that moment" do
      w = world()
      workflow!(w, "projects", phases(%{"implementacion" => "rosa"}))

      subscribe!(
        w,
        "marta",
        Enum.filter(Events.names(), &(not String.starts_with?(&1, "workflow.")))
      )

      %{case_id: case_id, work_id: analyse} = start!(w)
      plan = close!(w, analyse)
      update!(w, plan, %{state: :in_progress})
      later(w, 30)
      {:ok, _} = SweepLate.run(w.d)
      drop_actor(w, "rosa")
      close!(w, plan)
      add_actor(w, %{id: "rosa", kind: :person, roles: []})
      {:ok, _} = Resume.run(w.d, "marta", %{request_id: req(), id: case_id})

      {:ok, _} =
        Cancel.run(w.d, "marta", %{request_id: req(), id: case_id, reason: "Client left."})

      got = Enum.map(queued(w, "marta"), & &1.data)
      names = Enum.map(got, & &1.name)

      for name <-
            ~w(case.started case.advanced case.stalled case.resumed case.cancelled work.created
                     work.assigned work.state_changed work.closed work.overdue) do
        assert name in names, "#{name} was not queued"
      end

      of = fn name -> Enum.find(got, &(&1.name == name)) end

      assert %{
               phase: "analisis",
               case: "Acme",
               area: "projects",
               actor: "marta",
               case_id: ^case_id
             } =
               of.("case.started")

      assert %{phase: "analisis", title: "Analyse Acme", assignees: ["pedro"]} =
               of.("work.created")

      assert %{title: "Analyse Acme", outcome: :done, reason: "Ready."} = of.("work.closed")
      assert %{state: :in_progress, phase: "planificacion"} = of.("work.state_changed")

      assert %{phase: "implementacion", previous_phase: "planificacion", reason: reason} =
               of.("case.stalled")

      assert reason =~ "rosa"
      assert %{phase: "implementacion", assignees: ["rosa"]} = of.("case.resumed")
      assert %{reason: "Client left.", phase: "implementacion"} = of.("case.cancelled")
    end

    test "WF43 the end of a case is queued" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.finished"])

      %{work_id: analyse} = start!(w)
      analyse |> then(&close!(w, &1)) |> then(&close!(w, &1)) |> then(&close!(w, &1))

      assert [%{data: %{name: "case.finished", phase: "implementacion", assignees: []}}] =
               queued(w, "marta")
    end

    test "WF43 the changes of the workflow are queued with their reason" do
      w = world()
      created = workflow!(w)
      subscribe!(w, "marta", Enum.filter(Events.names(), &String.starts_with?(&1, "workflow.")))

      revise = fn ->
        {:ok, r} =
          Revise.run(w.d, "pedro", %{
            request_id: req(),
            id: created.workflow_id,
            name: "Delivery 2"
          })

        r.version_id
      end

      decide!(w, revise.(), :reject, %{reason: "Not yet."})
      decide!(w, revise.())

      {:ok, _} =
        Archive.run(w.d, "marta", %{request_id: req(), id: created.workflow_id, reason: "Old."})

      got = Enum.map(queued(w, "marta"), & &1.data)

      assert Enum.map(got, & &1.name) ==
               ~w(workflow.proposed workflow.rejected workflow.proposed workflow.approved workflow.archived)

      assert %{workflow: "Delivery 2", reason: "Not yet."} = Enum.at(got, 1)
      assert %{workflow: "Delivery 2", reason: "Old."} = List.last(got)
    end

    test "WF42 every event type of workflows and cases has a name to follow" do
      # a change of version is told to agents only, not by e-mail (WF65, ADR-131)
      for type <- Routing.workflow_types() -- ["CaseUpgraded"],
          do: assert(Events.by_type(type), type)

      refute Events.by_type("CaseUpgraded")
      assert length(Events.names()) == 16
    end
  end

  describe "asking" do
    test "WF39 an unknown event, an unknown phase and phases on workflow.* are refused naming them" do
      w = world()
      workflow!(w)

      assert {:error, %DomainError{code: :invalid_input, message: unknown}} =
               subscribe(w, "marta", ["case.exploded"])

      assert unknown =~ "case.exploded"
      for name <- Events.names(), do: assert(unknown =~ name)

      assert {:error, %DomainError{message: phase}} =
               subscribe(w, "marta", [{"case.advanced", ["deploy"]}])

      assert phase =~ "deploy"
      assert phase =~ "case.advanced"

      assert {:error, %DomainError{message: none}} =
               subscribe(w, "marta", [{"workflow.approved", ["analisis"]}])

      assert none =~ "workflow.approved"
      assert none =~ "phases"

      assert {:error, %DomainError{code: :invalid_input}} = subscribe(w, "marta", [])

      assert {:error, %DomainError{code: :invalid_input}} =
               subscribe(w, "marta", [{"case.advanced", []}])

      assert follows(w) == []
    end

    test "WF39 subscribing again adds events and replaces those repeated; subscription replaces all" do
      w = world()
      workflow!(w)

      %{subscription_id: id} =
        subscribe!(w, "marta", [{"case.advanced", ["analisis"]}, "case.blocked"])

      %{subscription_id: ^id, events: events} =
        subscribe!(w, "marta", [{"case.advanced", ["implementacion"]}, "case.finished"])

      assert Enum.map(events, &{&1.event, &1[:phases]}) == [
               {"case.advanced", ["implementacion"]},
               {"case.blocked", nil},
               {"case.finished", nil}
             ]

      {:ok, %{events: [%{event: "case.stalled"}]}} =
        GetFollow.run(w.d, "marta", %{
          id: id,
          request_id: req(),
          events: [%{event: "case.stalled"}]
        })

      {:ok, %{subscriptions: [%{subscription_id: ^id, workflow: "Delivery", events: [_]}]}} =
        ListFollows.run(w.d, "marta", %{})

      {:ok, %{subscription_id: ^id}} = Unsubscribe.run(w.d, "marta", %{request_id: req(), id: id})
      assert follows(w) == []
    end

    test "WF39 subscription marks the phases a later version no longer has" do
      w = world()
      created = workflow!(w)

      %{subscription_id: id} =
        subscribe!(w, "marta", [{"case.advanced", ["analisis", "implementacion"]}])

      {:ok, revised} =
        Revise.run(w.d, "pedro", %{
          request_id: req(),
          id: created.workflow_id,
          phases: [
            %{
              name: "analisis",
              responsible: %{person: "pedro"},
              closes: "c",
              work_title: "A {case}"
            }
          ]
        })

      decide!(w, revised.version_id)

      assert {:ok, %{events: [%{gone_phases: ["implementacion"]}]}} =
               GetFollow.run(w.d, "marta", %{id: id})
    end

    test "WF40 without access to the area it answers as if the workflow did not exist" do
      w = world()
      created = workflow!(w, "secret", nil, "marta")

      assert {:error, %DomainError{code: :not_found, message: hidden}} =
               subscribe(w, "pedro", ["case.blocked"], %{id: created.workflow_id})

      assert {:error, %DomainError{code: :not_found, message: missing}} =
               subscribe(w, "pedro", ["case.blocked"], %{id: "workflow_999"})

      assert String.replace(hidden, created.workflow_id, "X") ==
               String.replace(missing, "workflow_999", "X")

      assert {:error, %DomainError{code: :area_not_found}} =
               subscribe(w, "pedro", ["case.blocked"], %{area: "secret"})

      # also the phases are not told to whoever does not see it
      assert {:error, %DomainError{code: :not_found}} =
               subscribe(w, "pedro", [{"case.advanced", ["nope"]}], %{id: created.workflow_id})
    end

    test "WF40 nobody sees, changes or ends the subscription of another person" do
      w = world()
      workflow!(w)
      %{subscription_id: id} = subscribe!(w, "marta", ["case.blocked"])

      assert {:ok, %{subscriptions: []}} = ListFollows.run(w.d, "pedro", %{})
      assert {:error, %DomainError{code: :not_found}} = GetFollow.run(w.d, "pedro", %{id: id})

      assert {:error, %DomainError{code: :not_found}} =
               GetFollow.run(w.d, "pedro", %{
                 id: id,
                 request_id: req(),
                 events: [%{event: "case.started"}]
               })

      assert {:error, %DomainError{code: :not_found}} =
               Unsubscribe.run(w.d, "pedro", %{request_id: req(), id: id})

      assert [%{id: ^id, events: [%{event: "case.blocked"}]}] = follows(w)
    end

    test "WF47 with no mail configured it subscribes and says that nothing will be sent" do
      w = world()
      workflow!(w)
      FollowMailer.status(w.env, "marta", :no_mail)

      assert %{mail: false, mail_note: note} = subscribe!(w, "marta", ["case.blocked"])
      assert note =~ "nothing will be sent"

      FollowMailer.status(w.env, "marta", :no_address)
      assert %{mail: false, mail_note: address} = subscribe!(w, "marta", ["case.blocked"])
      assert address =~ "address"

      FollowMailer.status(w.env, "marta", :ok)
      assert %{mail: true} = subscribed = subscribe!(w, "marta", ["case.blocked"])
      refute Map.has_key?(subscribed, :mail_note)
    end
  end

  # ── SPRINT-126 ──────────────────────────────────────────────────────────────

  defp subscribe_entries!(w, who, entries, target \\ %{area: "projects"}) do
    cmd = Map.merge(%{request_id: req(), events: entries}, target)
    {:ok, result} = Subscribe.run(w.d, who, cmd)
    result
  end

  defp refusal(w, entry) do
    cmd = %{request_id: req(), area: "projects", events: [entry]}

    {:error, %DomainError{code: :invalid_input, message: message}} =
      Subscribe.run(w.d, "marta", cmd)

    message
  end

  defp sent(w, who), do: Enum.filter(FollowMailer.sent(w.env), &(&1.recipient == who))

  defp titled(name, title), do: %{event: name, title: title}

  describe "own titles and templates" do
    test "WF49 they are kept and shown with the subscription" do
      w = world()
      workflow!(w)

      entry = %{event: "case.blocked", title: "URGENT {{case.name}}", body: "{{reason}}"}
      %{subscription_id: id, events: [shown]} = subscribe_entries!(w, "marta", [entry])
      assert shown == entry

      assert {:ok, %{events: [^shown]}} = GetFollow.run(w.d, "marta", %{id: id})

      # an empty one is no template
      %{events: events} =
        subscribe_entries!(w, "marta", [%{event: "case.blocked", title: "", body: "  "}])

      assert events == [%{event: "case.blocked"}]
    end

    test "WF49 an unknown field and one of another event are refused naming those that can be used" do
      w = world()
      workflow!(w)
      usable = Enum.join(Events.fetch("case.blocked").fields, ", ")

      message = refusal(w, %{event: "case.blocked", title: "{{case.nmae}}"})
      assert message =~ "case.blocked"
      assert message =~ "{{case.nmae}}"
      assert message =~ usable

      message = refusal(w, %{event: "case.blocked", body: "{{summary}}"})
      assert message =~ "{{summary}}"
      assert message =~ usable

      assert refusal(w, %{event: "workflow.approved", body: "{{link}}"}) =~ "{{link}}"
      assert refusal(w, %{event: "case.blocked", title: String.duplicate("a", 201)}) =~ "200"
      assert refusal(w, %{event: "case.blocked", body: String.duplicate("a", 4001)}) =~ "4000"
      assert follows(w) == []
    end

    test "WF49 the length is bounded in bytes too" do
      w = world()
      workflow!(w)
      stacked = "a" <> String.duplicate("\u0301", 500_000)
      assert String.length(stacked) == 1

      assert refusal(w, %{event: "case.blocked", title: stacked}) =~ "200 characters"
      assert refusal(w, %{event: "case.blocked", body: stacked}) =~ "4000 characters"
      assert refusal(w, %{event: "case.blocked", title: stacked}) =~ "800 bytes"
      assert refusal(w, %{event: "case.blocked", body: stacked}) =~ "16000 bytes"
      assert follows(w) == []
    end

    test "WF49 the text is cleaned before it is checked and kept" do
      w = world()
      workflow!(w)

      assert refusal(w, %{event: "case.blocked", body: "{\u0001{summary}}"}) =~ "{{summary}}"

      %{events: [kept]} =
        subscribe_entries!(w, "marta", [
          %{event: "case.blocked", title: "a\u202Eb\u0007", body: "one\r\ntwo\u2028three\tend"}
        ])

      assert kept.title == "ab"
      assert kept.body == "one\ntwo\nthree\tend"
    end

    test "WF50 what has its own title or body goes alone, the rest grouped" do
      w = world()
      workflow!(w)

      subscribe_entries!(w, "marta", [
        %{event: "case.started"},
        %{event: "case.advanced"},
        titled("case.blocked", "URGENT {{case.name}} at {{phase}}")
      ])

      %{work_id: analyse} = start!(w)
      plan = close!(w, analyse)
      block!(w, close!(w, plan))

      assert %{sent: 2} = send!(w)
      assert [grouped, own] = sent(w, "marta")

      assert Enum.map(grouped.items, & &1.name) ==
               ~w(case.started case.advanced case.advanced case.advanced)

      refute Enum.any?(grouped.items, &Map.has_key?(&1, :template))

      assert [%{name: "case.blocked", template: %{title: "URGENT {{case.name}} at {{phase}}"}}] =
               own.items

      refute own.over_limit
      assert queued(w, "marta") == []
    end

    test "WF50 the templates are the ones the subscription has when sending" do
      w = world()
      workflow!(w)
      subscribe_entries!(w, "marta", [titled("case.started", "old")])
      start!(w)
      subscribe_entries!(w, "marta", [titled("case.started", "new")])

      assert %{sent: 1} = send!(w)
      assert [%{template: %{title: "new"}}] = items(w, "marta")
    end

    test "WF50 a subscription of SPRINT-125, with no templates, goes on as before" do
      w = world()
      created = workflow!(w)

      old = %Follow{
        id: "wfsub_old",
        recipient: "marta",
        workflow_id: created.workflow_id,
        area: "projects",
        events: [%{event: "case.started", phases: nil}],
        created_at: ~U[2026-01-01 00:00:00Z]
      }

      w.d.uow.in_area(w.d.scope, "projects", &(:ok = w.d.follows.save(&1, old)))
      start!(w, "One")
      start!(w, "Two")

      assert %{sent: 1} = send!(w)
      assert [%{items: [first, second], over_limit: false}] = sent(w, "marta")
      refute Map.has_key?(first, :template) or Map.has_key?(second, :template)

      assert {:ok, %{events: [%{event: "case.started"}]}} =
               GetFollow.run(w.d, "marta", %{id: "wfsub_old"})
    end
  end

  describe "thirty mails an hour" do
    defp busy_world(config \\ %{}) do
      w = world(config)
      workflow!(w)
      subscribe_entries!(w, "marta", [titled("case.started", "{{case.name}}")])
      w
    end

    defp told(w), do: Enum.map(items(w, "marta"), & &1.case)

    test "WF51 mail 31 of an hour goes grouped and says so, and every event is told once" do
      w = busy_world()
      for n <- 1..33, do: start!(w, "c#{n}")

      assert %{sent: 31} = send!(w)
      mails = sent(w, "marta")
      assert Enum.map(mails, &length(&1.items)) == List.duplicate(1, 30) ++ [3]
      assert Enum.map(mails, & &1.over_limit) == List.duplicate(false, 30) ++ [true]
      refute Enum.any?(List.last(mails).items, &Map.has_key?(&1, :template))

      # what comes within the hour waits, and nothing of it is lost
      start!(w, "c34")
      start!(w, "c35")
      later(w, 0)
      assert %{sent: 0, failed: 0} = send!(w)
      assert length(queued(w, "marta")) == 2

      later(w, 1)
      Env.update(w.env, &%{&1 | clock: DateTime.add(&1.clock, 1, :second)})
      assert %{sent: 2} = send!(w)
      assert Enum.sort(told(w)) == Enum.sort(for(n <- 1..35, do: "c#{n}"))
      assert queued(w, "marta") == []
    end

    test "WF51 a run cut by its bounds keeps counting, and a failed mail is not counted" do
      w = busy_world(%{follow_mails_per_run: 20, follow_mails_per_hour: 3})
      for n <- 1..2, do: start!(w, "c#{n}")

      FollowMailer.fail(w.env, ["marta"])
      assert %{sent: 0, failed: 1} = send!(w)
      assert %{sent: 0, failed: 1} = send!(w)
      FollowMailer.fail(w.env, [])
      assert %{sent: 2} = send!(w)

      for n <- 3..6, do: start!(w, "c#{n}")
      assert %{sent: 2} = send!(w)
      assert Enum.map(sent(w, "marta"), & &1.over_limit) == [false, false, false, true]
      assert Enum.sort(told(w)) == Enum.sort(for(n <- 1..6, do: "c#{n}"))
    end

    test "WF51 the count survives ending the subscription and starting it again" do
      w = busy_world(%{follow_mails_per_hour: 1})
      start!(w, "c1")
      assert %{sent: 1} = send!(w)

      [follow] = follows(w)
      {:ok, _} = Unsubscribe.run(w.d, "marta", %{request_id: req(), id: follow.id})
      subscribe_entries!(w, "marta", [titled("case.started", "{{case.name}}")])
      start!(w, "c2")

      assert %{sent: 1} = send!(w)
      assert [_, %{over_limit: true}] = sent(w, "marta")
    end
  end

  describe "a mail that always fails" do
    defp poisoned(w), do: FollowMailer.fail_items(w.env, &(&1[:case] == "poison"))

    defp delivered(w), do: w |> items("marta") |> Enum.map(& &1.case) |> Enum.sort()

    # with a title of its own every item goes alone
    defp own_mails(w),
      do: subscribe_entries!(w, "marta", [%{event: "case.started", title: "{{case.name}}"}])

    test "WF51 it does not hold back what waited over the hourly limit" do
      w = world(%{follow_mails_per_hour: 1})
      workflow!(w)
      own_mails(w)

      for name <- ~w(c1 c2) do
        start!(w, name)
        send!(w)
      end

      # both wait for the hour, the one that fails queued first
      start!(w, "poison")
      start!(w, "c4")
      poisoned(w)
      send!(w)

      for _ <- 1..3 do
        later(w, 2)
        send!(w)
      end

      assert delivered(w) == ~w(c1 c2 c4)
      assert Enum.map(queued(w, "marta"), & &1.data.case) == ["poison"]
    end

    test "WF51 it does not hold back what an outage left tried" do
      w = world()
      workflow!(w)
      own_mails(w)
      FollowMailer.fail(w.env, ["marta"])

      for name <- ~w(poison c2 c3) do
        start!(w, name)
        assert %{sent: 0, failed: 1} = send!(w)
        later(w, 1)
      end

      FollowMailer.fail(w.env, [])
      poisoned(w)

      for _ <- 1..2 do
        send!(w)
        later(w, 1)
      end

      assert delivered(w) == ~w(c2 c3)
      assert Enum.map(queued(w, "marta"), & &1.data.case) == ["poison"]
    end

    test "WF50 a grouped mail that failed does not take in what comes after it" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      poisoned(w)
      start!(w, "poison")
      assert %{sent: 0, failed: 1} = send!(w)

      for name <- ~w(c2 c3) do
        later(w, 1)
        start!(w, name)
        send!(w)
      end

      assert delivered(w) == ~w(c2 c3)
    end

    test "WF51 the mail above the limit takes in what failed before" do
      w = busy_world(%{follow_mails_per_hour: 1})
      poisoned(w)
      start!(w, "poison")
      send!(w)
      later(w, 2)
      start!(w, "c2")
      start!(w, "c3")

      assert %{sent: 1, failed: 1} = send!(w)
      assert delivered(w) == ~w(c2)

      later(w, 2)
      send!(w)
      later(w, 2)
      send!(w)
      assert delivered(w) == ~w(c2 c3)
    end

    test "WF51 who waits for the hour does not take the run from the others" do
      w = busy_world(%{follow_mails_per_hour: 1})

      for name <- ~w(c1 c2) do
        start!(w, name)
        send!(w)
      end

      start!(w, "c3")
      send!(w)
      subscribe!(w, "pedro", ["case.started"])
      start!(w, "c4")

      assert {:ok, %{sent: 1}} =
               SendMails.run(%{w.d | config: %{w.d.config | follow_mails_per_run: 1}})

      assert [%{case: "c4"}] = items(w, "pedro")
      assert Enum.all?(queued(w, "marta"), &is_nil(&1.tried_at))
    end
  end

  describe "what waits above the limit" do
    defp a_minute(w),
      do: Env.update(w.env, &%{&1 | clock: DateTime.add(&1.clock, 1, :minute)})

    defp shape(w), do: Enum.map(sent(w, "marta"), &{length(&1.items), &1.over_limit})

    defp told_once(w), do: w |> items("marta") |> Enum.map(& &1.case) |> Enum.sort()

    defp limited do
      w = world(%{follow_mails_per_hour: 2})
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      w
    end

    test "WF51 after an outage, what is above the limit goes in one mail" do
      w = limited()
      FollowMailer.fail(w.env, ["marta"])

      for n <- 1..20 do
        start!(w, "c#{n}")
        assert %{sent: 0, failed: 1} = send!(w)
        a_minute(w)
      end

      FollowMailer.fail(w.env, [])
      assert %{sent: 3} = send!(w)

      assert shape(w) == [{1, false}, {1, false}, {18, true}]
      assert told_once(w) == Enum.sort(for n <- 1..20, do: "c#{n}")
      assert queued(w, "marta") == []
    end

    test "WF51 a bad row holds the mail above the limit until the hour passes, no longer" do
      w = limited()
      poisoned(w)
      start!(w, "poison")
      send!(w)

      for name <- ~w(c1 c2) do
        a_minute(w)
        start!(w, name)
        assert %{sent: 1} = send!(w)
      end

      a_minute(w)
      start!(w, "c3")
      start!(w, "c4")
      assert %{sent: 0, failed: 1} = send!(w)
      a_minute(w)
      assert %{sent: 0, failed: 1} = send!(w)

      # what failed before stays apart from what was never tried
      assert [c3, c4, poison] = queued(w, "marta") |> Enum.sort_by(& &1.data.case)

      assert c3.tried_at == c4.tried_at
      assert DateTime.before?(poison.tried_at, c3.tried_at)

      later(w, 2)
      send!(w)
      a_minute(w)
      send!(w)

      assert told_once(w) == ~w(c1 c2 c3 c4)
      assert Enum.map(queued(w, "marta"), & &1.data.case) == ["poison"]
    end

    test "WF51 having no mail is not a try: once there is one, all that waited goes in one mail" do
      w = limited()
      FollowMailer.status(w.env, "marta", :no_mail)

      for name <- ~w(c1 c2 c3) do
        start!(w, name)
        assert %{sent: 0, failed: 0} = send!(w)
        a_minute(w)
      end

      assert Enum.all?(queued(w, "marta"), &is_nil(&1.tried_at))

      FollowMailer.status(w.env, "marta", :ok)
      assert %{sent: 1} = send!(w)
      assert shape(w) == [{3, false}]
    end
  end

  describe "the summary of a finished case" do
    test "WF52 it is made when sending, with the phases, who closed each and the durations" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.finished"])

      %{work_id: analyse} = start!(w)
      later(w, 2)
      plan = close!(w, analyse)
      later(w, 3)
      build = close!(w, plan)
      close!(w, build)

      assert %{sent: 1} = send!(w)
      assert [%{name: "case.finished", summary: summary}] = items(w, "marta")

      assert summary.total_seconds == 5 * 3600

      assert [
               %{phase: "analisis", visit: 1, closed_by: "pedro", outcome: :done},
               %{phase: "planificacion", duration_seconds: 10_800},
               %{phase: "implementacion", duration_seconds: 0}
             ] = summary.steps

      # only the phases: nothing that hangs from the case, no work and no claim
      for step <- summary.steps do
        assert Map.keys(step) --
                 ~w(phase visit closed_by approved_by outcome branch duration_seconds)a ==
                 []
      end

      assert Enum.sort(Map.keys(summary)) == [:steps, :total_seconds]
    end

    test "WF52 an actor who does not see the area gets none" do
      w = world()
      workflow!(w, "secret", nil, "marta")
      %{work_id: analyse, case_id: id} = start!(w, "Deal", "secret")
      close!(w, close!(w, close!(w, analyse, "marta"), "marta"), "marta")

      assert %{steps: [_, _, _]} = Summary.of(w.d, Context.resolve(w.d, "marta"), id)
      assert Summary.of(w.d, Context.resolve(w.d, "pedro"), id) == nil
    end

    test "WF52 who lost the area before the run gets no summary" do
      w = world()
      workflow!(w, "secret", nil, "marta")
      subscribe!(w, "marta", ["case.finished"], %{area: "secret"})
      %{work_id: analyse} = start!(w, "Deal", "secret")
      plan = close!(w, analyse, "marta")
      build = close!(w, plan, "marta")
      close!(w, build, "marta")

      set_actor(w, "marta", %{roles: []})
      assert %{sent: 0} = send!(w)
      assert FollowMailer.sent(w.env) == []
    end
  end

  describe "leaving from the mail" do
    setup do
      w = world()
      workflow!(w)
      %{subscription_id: id} = subscribe!(w, "marta", ["case.started"])
      {:ok, w: w, id: id}
    end

    test "WF53 looking ends nothing and names the workflow", %{w: w, id: id} do
      assert {:ok, %{workflow: "Delivery"}} = PeekStop.run(w.d, %{id: id})
      assert [%{id: ^id}] = follows(w)
    end

    test "WF53 it ends only that subscription, once, and what waited", %{w: w, id: id} do
      %{subscription_id: other} = subscribe!(w, "pedro", ["case.started"])
      start!(w)

      assert {:ok, %{removed: true}} = Stop.run(w.d, %{id: id})
      assert Enum.map(follows(w), & &1.id) == [other]
      assert queued(w, "marta") == []
      assert [_] = queued(w, "pedro")

      assert {:error, %DomainError{code: :not_found}} = Stop.run(w.d, %{id: id})
      assert {:error, %DomainError{code: :not_found}} = PeekStop.run(w.d, %{id: id})
      assert {:error, %DomainError{code: :not_found}} = Stop.run(w.d, %{id: "wfsub_nope"})
      assert {:error, %DomainError{code: :not_found}} = Stop.run(w.d, %{id: nil})

      start!(w, "Next")
      assert queued(w, "marta") == []
    end

    test "WF53 a suspended or deleted network answers as for an unknown one", %{w: w, id: id} do
      for status <- [:suspended, :deleted] do
        Env.update_net(w.d.scope, &Map.put(&1, :status, status))

        assert {:error, %DomainError{code: :not_found}} = PeekStop.run(w.d, %{id: id}),
               "#{status}"

        assert {:error, %DomainError{code: :not_found}} = Stop.run(w.d, %{id: id}), "#{status}"
      end

      assert [_] = follows(w)
    end

    test "WF53 who no longer sees the workflow is not told its name, and may still leave" do
      {w, draft, id} = approver_of_a_draft()
      archive_and_demote(w, draft)

      assert {:ok, %{workflow: nil}} = PeekStop.run(w.d, %{id: id})
      assert {:ok, %{removed: true}} = Stop.run(w.d, %{id: id})
    end
  end

  describe "WF5 a workflow the person no longer sees" do
    # eva follows, while she approves in the area, a workflow that never had an approved version
    defp approver_of_a_draft do
      w = world()
      set_actor(w, "eva", %{roles: ["role:partner"]})

      {:ok, draft} =
        Propose.run(w.d, "marta", %{
          request_id: req(),
          area: "projects",
          name: "Hidden draft",
          phases: phases(all("marta"))
        })

      %{subscription_id: id} =
        subscribe!(w, "eva", ["workflow.archived"], %{id: draft.workflow_id})

      {w, draft, id}
    end

    defp archive_and_demote(w, draft) do
      {:ok, _} =
        Archive.run(w.d, "marta", %{
          request_id: req(),
          id: draft.workflow_id,
          reason: "Secret reason."
        })

      set_actor(w, "eva", %{roles: ["role:auditor"]})
    end

    test "WF5 its mail is not sent, and is dropped rather than retried" do
      {w, draft, _id} = approver_of_a_draft()
      archive_and_demote(w, draft)
      assert [_] = queued(w, "eva")

      assert %{sent: 0, failed: 0} = send!(w)
      assert mails(w, "eva") == []
      assert queued(w, "eva") == []
    end

    test "WF5 it is left out of the subscriptions and answers as an unknown one" do
      {w, draft, id} = approver_of_a_draft()
      assert {:ok, %{subscriptions: [_]}} = ListFollows.run(w.d, "eva", %{})
      archive_and_demote(w, draft)

      assert {:ok, %{subscriptions: []}} = ListFollows.run(w.d, "eva", %{})

      for cmd <- [
            %{id: id},
            %{id: id, request_id: req(), events: [%{event: "case.started", phases: ["x"]}]}
          ] do
        assert {:error, %DomainError{code: :not_found, message: message}} =
                 GetFollow.run(w.d, "eva", cmd)

        assert message == "Subscription #{id} not found"
      end
    end

    test "WF5 the subscription is kept, and its owner can still end it" do
      {w, _draft, id} = approver_of_a_draft()
      set_actor(w, "eva", %{roles: ["role:auditor"]})
      send!(w)
      assert [_] = follows(w)

      assert {:ok, result} = Unsubscribe.run(w.d, "eva", %{request_id: req(), id: id})
      assert result == %{subscription_id: id, removed: true}
      assert follows(w) == []
    end
  end

  describe "the queue" do
    test "WF44 a subscription made while a run reads keeps what was queued for it" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      start!(w)

      late = fn ->
        follow = %Follow{
          id: "wfsub_late",
          recipient: "marta",
          workflow_id: hd(follows(w)).workflow_id,
          area: "projects",
          events: [%{event: "case.started", phases: nil}],
          created_at: ~U[2026-01-01 00:00:00Z]
        }

        w.d.uow.in_area(w.d.scope, "projects", fn tx ->
          :ok = w.d.follows.save(tx, follow)

          :ok =
            w.d.follows.enqueue(tx, %{
              follow_id: "wfsub_late",
              recipient: "marta",
              event_id: "event_late",
              queued_at: w.d.clock.now(w.d.scope),
              data: %{name: "case.started", case: "Late", at: w.d.clock.now(w.d.scope)}
            })
        end)
      end

      Process.put(Between, late)
      {:ok, _} = SendMails.run(%{w.d | follows: Between})
      Process.delete(Between)
      send!(w)

      assert "Late" in Enum.map(items(w, "marta"), & &1.case)
    end

    test "WF44 one visibility check by subscription, not by item" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      for n <- 1..5, do: start!(w, "c#{n}")

      Process.put(CountingWorkflows, 0)
      assert {:ok, %{sent: 1}} = SendMails.run(%{w.d | workflows: CountingWorkflows})

      # one to make the mail, one to look for more, one for the archived ones
      assert Process.get(CountingWorkflows) <= 3
    end

    test "WF46 a case that finishes while the sweep looks keeps its last mail" do
      w = world()
      created = workflow!(w)
      subscribe!(w, "marta", ["case.cancelled"])
      %{case_id: case_id} = start!(w)

      {:ok, _} =
        Archive.run(w.d, "marta", %{request_id: req(), id: created.workflow_id, reason: "Old."})

      Process.put(FinishingBetweenReads, fn ->
        {:ok, _} = Cancel.run(w.d, "marta", %{request_id: req(), id: case_id, reason: "Over."})
      end)

      d = %{w.d | follows: FinishingBetweenReads.Follows, cases: FinishingBetweenReads.Cases}
      {:ok, _} = SendMails.run(d)
      send!(w)

      assert mails(w, "marta") == [[{"case.cancelled", "analisis"}]]
      assert follows(w) == []
    end

    test "WF42 a work event is filtered by the phase of the work" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", [{"work.created", ["implementacion"]}])

      %{work_id: analyse} = start!(w)
      plan = close!(w, analyse)
      assert queued(w, "marta") == []

      close!(w, plan)
      send!(w)
      assert mails(w, "marta") == [[{"work.created", "implementacion"}]]
    end

    test "WF41 the log of a lost mail says which event and network, never a title or a reason" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      broken = %{w | d: %{w.d | follows: Tejente.Knowledge.Test.InMemory.BrokenFollowStore}}

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          %{work_id: work} = start!(broken, "Secret client")
          block!(broken, work, "Secret reason")
        end)

      assert log =~ ~r/CaseStarted event_\S+ in acme/
      assert log =~ ~r/WorkStateChanged event_\S+ in acme/
      refute log =~ "Secret"
      refute log =~ "Analyse"
    end

    test "WF43 the mail of a reopened work says who has it after reopening" do
      w = world()

      reopening = %{
        name: "analisis",
        responsible: %{role: "role:employee"},
        closes: "c",
        work_title: "Analyse {case}",
        expected_time: "P1D",
        on_overdue: "reopen"
      }

      workflow!(w, "projects", [reopening])
      subscribe!(w, "marta", ["work.state_changed"])
      %{work_id: work} = start!(w)
      update!(w, work, %{state: :in_progress})
      send!(w)
      later(w, 30)
      {:ok, %{reopened: [^work]}} = SweepLate.run(w.d)

      assert [%{data: %{state: :open, assignees: [], role: "role:employee"}}] =
               queued(w, "marta")
    end

    test "WF41 an error looking for subscriptions does not stop the case" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      broken = %{w | d: %{w.d | follows: Tejente.Knowledge.Test.InMemory.BrokenFollowStore}}

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert %{case_id: _} = start!(broken, "Secret client")
        end)

      assert log =~ "RuntimeError"
      refute log =~ "Secret client"
    end

    test "WF43 a change made by the person's own user is told too" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      start!(w)
      send!(w)
      assert [%{actor: "marta"}] = items(w, "marta")
    end

    test "PF13 a subscription is not ended for what a shared configuration does not know yet" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])

      {:ok, _} = SendMails.run(Tejente.Knowledge.Test.OldAccess.shared(w.d))

      assert [%{recipient: "marta"}] = follows(w)
    end

    test "WF40 losing access between the event and the run sends nothing and ends the subscription" do
      w = world()
      workflow!(w, "secret", nil, "marta")
      set_actor(w, "eva", %{roles: ["role:partner"]})
      subscribe!(w, "eva", ["case.started"], %{area: "secret"})
      start!(w, "Acme", "secret")
      set_actor(w, "eva", %{roles: ["role:auditor"]})

      send!(w)
      assert mails(w, "eva") == []
      assert follows(w) == []

      # getting it back does not revive it
      set_actor(w, "eva", %{roles: ["role:partner"]})
      start!(w, "Again", "secret")
      send!(w)
      assert mails(w, "eva") == []
    end

    test "WF40 losing access ends the subscription also with nothing waiting" do
      w = world()
      workflow!(w, "secret", nil, "marta")
      set_actor(w, "eva", %{roles: ["role:partner"]})
      subscribe!(w, "eva", ["case.started"], %{area: "secret"})
      set_actor(w, "eva", %{roles: ["role:auditor"]})
      send!(w)
      assert follows(w) == []
    end

    test "WF43 a pending version is told only to who may see it" do
      w = world()
      created = workflow!(w)
      subscribe!(w, "marta", ["workflow.proposed", "workflow.rejected"])
      subscribe!(w, "ana", ["workflow.proposed", "workflow.rejected"])
      subscribe!(w, "pedro", ["workflow.proposed", "workflow.rejected"])

      {:ok, r} =
        Revise.run(w.d, "rosa", %{
          request_id: req(),
          id: created.workflow_id,
          name: "Hidden draft"
        })

      send!(w)
      decide!(w, r.version_id, :reject, %{reason: "No."})
      send!(w)

      assert [[{"workflow.proposed", _}], [{"workflow.rejected", _}]] = mails(w, "marta")
      assert mails(w, "ana") == []
      assert mails(w, "pedro") == []
      assert queued(w, "ana") == []
      # they keep the subscription: it is the version they do not see
      assert length(follows(w)) == 3
    end

    test "WF46 leaving the network removes the subscriptions and the queue" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      start!(w)
      assert [_] = queued(w, "marta")

      :ok =
        MemberRemovedSubscriber.handle(%MemberRemoved{network_id: "acme", actor_id: "marta"}, w.d)

      assert follows(w) == []
      assert queued(w, "marta") == []
    end

    test "WF46 an archived workflow ends the subscription when no case of it is open and all was sent" do
      w = world()
      created = workflow!(w)
      subscribe!(w, "marta", ["workflow.archived", "case.cancelled"])
      %{case_id: case_id} = start!(w)

      {:ok, _} =
        Archive.run(w.d, "marta", %{request_id: req(), id: created.workflow_id, reason: "Old."})

      send!(w)
      assert [_] = follows(w)

      {:ok, _} = Cancel.run(w.d, "marta", %{request_id: req(), id: case_id, reason: "Over."})
      send!(w)

      assert mails(w, "marta") == [
               [{"workflow.archived", nil}],
               [{"case.cancelled", "analisis"}]
             ]

      assert follows(w) == []

      assert {:error, %DomainError{code: :invalid_transition}} =
               subscribe(w, "marta", ["case.started"], %{id: created.workflow_id})
    end

    test "WF45 a mail that fails is sent on the next run, without repeating the ones that went out" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      subscribe!(w, "ana", ["case.started"])
      start!(w)
      notices = w.d.outbox.pending(w.d.scope, 100)

      FollowMailer.fail(w.env, ["ana"])
      assert %{sent: 1, failed: 1} = send!(w)
      FollowMailer.fail(w.env, [])
      assert %{sent: 1, failed: 0} = send!(w)

      assert length(mails(w, "marta")) == 1
      assert length(mails(w, "ana")) == 1
      assert w.d.outbox.pending(w.d.scope, 100) == notices
    end

    test "WF45 after 48 hours it is dropped" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      start!(w)

      FollowMailer.fail(w.env, ["marta"])
      send!(w)
      later(w, 47)
      send!(w)
      assert [_] = queued(w, "marta")

      later(w, 2)
      FollowMailer.fail(w.env, [])
      assert %{sent: 0} = send!(w)
      assert queued(w, "marta") == []
      assert mails(w, "marta") == []
    end

    test "WF44 a run sends a bounded number of mails and stops when its time is spent" do
      w = world(%{follow_mails_per_run: 2})
      workflow!(w)
      for who <- ~w(marta ana pedro), do: subscribe!(w, who, ["case.started"])
      start!(w)

      assert %{sent: 2} = send!(w)
      assert %{sent: 1} = send!(w)

      w2 = world(%{follow_send_seconds: 60})
      workflow!(w2)
      for who <- ~w(marta ana pedro), do: subscribe!(w2, who, ["case.started"])
      start!(w2)
      # a mail server that takes 40 seconds for each mail
      FollowMailer.on_send(w2.env, fn ->
        Env.update(w2.env, &%{&1 | clock: DateTime.add(&1.clock, 40, :second)})
      end)

      assert %{sent: 2} = send!(w2)
      assert %{sent: 1} = send!(w2)
    end

    test "WF44 no mail is sent inside a transaction" do
      w = world()
      workflow!(w)
      subscribe!(w, "marta", ["case.started"])
      start!(w)
      locks = Env.get(w.env, & &1.locks)

      FollowMailer.on_send(w.env, fn ->
        assert :sys.get_state(locks).held == MapSet.new()
      end)

      assert %{sent: 1} = send!(w)
    end
  end
end
