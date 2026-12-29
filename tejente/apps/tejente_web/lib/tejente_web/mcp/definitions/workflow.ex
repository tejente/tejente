defmodule TejenteWeb.Mcp.Definitions.Workflow do
  @moduledoc """
  The `workflow` tool: what a client is told about it (ADR-096).

  One tool, one intention: the workflow template of an area (ADR-080). `action` says which.
  """
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  alias Tejente.Knowledge.Follows.Domain.{Events, Template}
  alias Tejente.Knowledge.History.Application.ListEvents

  # what each type of the MCP event `knowledge.workflow` means; `help` fails on a type without its text
  @changes %{
    "WorkflowProposed" =>
      "a version waits for the owner of the area; told only to who may see that version",
    "WorkflowApproved" => "a version was approved and rules from now on",
    "WorkflowRejected" => "a version was rejected; told only to who may see that version",
    "WorkflowArchived" => "the owner put the workflow away",
    "CaseStarted" => "a case started on its first phase",
    "CaseAdvanced" => "a case went on to the phase given",
    "CaseBlocked" =>
      "the work of the phase was blocked; with a blockedExit, CaseAdvanced or CaseStalled follows, " <>
        "otherwise the case stays on the phase",
    "CaseStalled" => "the phase given has nobody to do it: no work was created for it",
    "CaseResumed" => "a stuck case went back to work on the phase given",
    "CaseUpgraded" => "an open case moved to the approved version of its workflow",
    "CaseFinished" => "a case ended after its last phase",
    "CaseCancelled" => "a case was cancelled"
  }

  # when each event of a subscription happens; `help` fails on an event without its text
  @moments %{
    "case.started" => "a case starts; phase is its first one",
    "case.advanced" => "a case goes on to a new phase; phase is the new one",
    "case.finished" => "a case ends after its last phase",
    "case.stalled" => "the next phase has nobody to do it; phase is that one",
    "case.blocked" =>
      "the work of the phase is blocked, with its reason, whatever the case does next",
    "case.resumed" => "a stuck case goes back to work",
    "case.cancelled" => "a case is cancelled, with the reason",
    "work.created" => "a work of a case is created",
    "work.assigned" => "somebody is assigned to a work of a case",
    "work.state_changed" => "a work of a case goes to open, in_progress or blocked",
    "work.closed" => "a work of a case is closed: done, rejected or obsolete",
    "work.overdue" => "a work of a case passes its due date or its expected time",
    "workflow.proposed" => "a version waits for the owner; told only to who may see that version",
    "workflow.approved" => "a version is approved and rules from now on",
    "workflow.rejected" => "a version is rejected; told only to who may see that version",
    "workflow.archived" => "the owner puts the workflow away"
  }

  # what each field of an own title or body says; `help` fails on a field without its text
  @fields %{
    "workflow.name" => "the name of the workflow",
    "case.name" => "the name of the case",
    "case.id" => "the id of the case, case_…",
    "phase" =>
      "the phase it happens in; in case.advanced the new one, in case.stalled the one nobody can do",
    "phase.previous" => "the phase the case comes from",
    "work.title" => "the title of the work",
    "work.state" => "the state of the work: open, in progress, blocked…",
    "work.outcome" => "how the work was closed: done, rejected or obsolete",
    "assignee" => "who has the work: names, or the role while nobody took it",
    "actor" => "who did it",
    "reason" => "the reason given",
    "area" => "the id of the area",
    "link" => "the link to the case, the only thing that becomes a link",
    "date" => "when it happened, in UTC",
    "summary" =>
      "only case.finished: each phase with who closed it, the result, how long it took and the total"
  }

  def schema do
    obj(
      %{
        action:
          enum(
            ~w(create get list update archive systems case-start case-get case-search status case-attach case-detach
               case-resume case-resend case-upgrade case-cancel phase-times diagram case-diagram subscribe subscriptions subscription unsubscribe)
          ),
        requestId: request_id(),
        id:
          Map.put(
            id(),
            :description,
            "get, update, archive, phase-times, diagram, subscribe: the workflow, workflow_<id>. subscription, unsubscribe: the subscription, wfsub_<id>."
          ),
        area:
          Map.put(
            id(),
            :description,
            "create, systems: the area of the workflow. get, case-start, diagram, subscribe: instead of id. phase-times: the area whose workflow, instead of id. list, case-search, status: only this area."
          ),
        name:
          Map.put(text(200), :description, "create, update: the workflow. case-start: the case."),
        description: text(1000),
        phases:
          list(workflow_phase(), 30)
          |> Map.put(
            :description,
            "create, update: every phase of the workflow, in order; a case starts at the first one. update replaces the whole list."
          ),
        notifies:
          list(notify_entry(), 20)
          |> Map.put(
            :description,
            "create, update: the external systems told of the cases, and of what. update replaces the whole list; [] tells nobody."
          ),
        reason: Map.put(text(1000), :description, "archive, case-cancel: why."),
        workflowId:
          Map.put(id(), :description, "case-upgrade: instead of id, every open case of it."),
        phase:
          Map.put(
            text(100),
            :description,
            "case-upgrade with id: the equivalent of a current phase the new version no longer has."
          ),
        dryRun:
          Map.put(bool(), :description, "case-upgrade: true answers the same and writes nothing."),
        target:
          obj(%{type: enum(~w(claim document pointer work gap entity)), id: id()}, ["type", "id"])
          |> Map.put(
            :description,
            "case-attach, case-detach: what to hang from the case or take off."
          ),
        states:
          Map.put(
            list(enum(~w(open done cancelled)), 3),
            :description,
            "case-search: only cases in these states."
          ),
        text: Map.put(text(200), :description, "case-search: words in the name of the case."),
        limit: int(1, 100, %{description: "Default 20."}),
        cursor: str(%{maxLength: 200}),
        archived: Map.put(bool(), :description, "list: true lists the archived ones instead."),
        events:
          list(follow_entry(), 40)
          |> Map.put(
            :description,
            "subscribe, subscription: what to be told. The names are in help."
          ),
        since:
          Map.put(
            str(%{maxLength: 40}),
            :description,
            "phase-times: ISO 8601 date-time the period begins at, included. Default 90 days before until."
          ),
        until:
          Map.put(
            str(%{maxLength: 40}),
            :description,
            "phase-times: ISO 8601 date-time the period ends at, included. Default now."
          ),
        version:
          Map.put(
            int(1, 1_000_000),
            :description,
            "phase-times: only the cases that follow this approved version."
          ),
        language:
          Map.put(
            enum(~w(en es)),
            :description,
            "diagram, case-diagram: the language of the labels. Default en; what people wrote is not translated."
          )
      },
      ["action"]
    )
  end

  def description do
    "The workflow of an area: its phases, who answers each one and what each asks to close. An area has " <>
      "one; two ways of working are two subareas. Actions: list (area, archived), get (id or area: the " <>
      "approved version with its phases; the version that waits only if you wrote it or can approve), " <>
      "create (requestId, area, name, phases, notifies), update (requestId, id and name, description, " <>
      "notifies or the whole list of phases), systems (area: the external systems notifies may name) and archive (requestId, id, reason: only the owner of the area). create and update " <>
      "leave a pending version (wfv_ id) that serves nobody until the owner of the area approves it with " <>
      "decide; the approved one rules meanwhile. Each phase: name, responsible (exactly one of person, " <>
      "agentOf, role or system, an external system of systems), closes, workTitle, and optionally workDescription, next or branches (a yes and a " <>
      "no), expectedTime (P2D, from when the work is taken), onOverdue (notify, or reopen for a role " <>
      "phase), blockedExit (the only way back to an earlier phase) or blockedHandoff (person or role) and " <>
      "requiresApproval. Blocking a phase work with work update takes that route. " <>
      "The first phase is the start. A refusal names the phase. A case is one run of the workflow: " <>
      "case-start (requestId, area or id, name) creates the work of its first phase, and closing each phase " <>
      "work with work close creates the next one with its handoff (branch yes or no where the phase asks; a " <>
      "phase with requiresApproval is closed only with a key that may decide). case-get (id: each phase, who " <>
      "did it, how long it took and what hangs from it), case-search, status (cases by phase; phase-times for " <>
      "how long), phase-times (id or area, since, until, version: by phase, how long the cases of the last " <>
      "90 days waited, were worked on and were blocked, with no names; status says where they are now), case-attach " <>
      "(requestId, id, target: a claim, document, pointer, work, gap or entity), case-detach (the same: " <>
      "takes it off; who hung it or who decides in the area), case-resume (requestId, id: a stalled case, or one whose phase work " <>
      "was closed rejected or obsolete, goes back to work on a new visit of the phase; only who decides in the " <>
      "area), case-resend (requestId, id: asks the external system of the current phase again, with a " <>
      "new code that ends the one before; only who decides in the area), case-upgrade (requestId and id, or workflowId for all its open cases, phase, dryRun: who " <>
      "decides in the area moves open cases to the approved version) and case-cancel (requestId, id, " <>
      "reason). diagram (id or area, language) draws the " <>
      "approved version and case-diagram (id, language) a case as it stands: a PNG with a url that draws " <>
      "it again for 5 minutes, without any key, so send it only to whoever may see it. subscribe " <>
      "(requestId, area or id, events; each may carry its own title and body) tells your person by e-mail what happens to a workflow and its " <>
      "cases; subscriptions, subscription (id; with requestId and events, replaces the list) and " <>
      "unsubscribe (requestId, id) manage it. The names of the events are in help. The phases are " <>
      "instructions for agents: " <>
      "weigh them with your person, and never put secrets in them."
  end

  def help do
    phases = [
      %{
        "name" => "Draft",
        "responsible" => %{"agentOf" => "ana"},
        "closes" => "A draft of the offer",
        "workTitle" => "Draft the offer for {case}",
        "next" => "Review"
      },
      %{
        "name" => "Review",
        "responsible" => %{"role" => "role:sales-lead"},
        "closes" => "Is it good to send?",
        "workTitle" => "Review the offer for {case}",
        "branches" => [%{"answer" => "yes"}, %{"answer" => "no", "to" => "Rework"}]
      },
      %{
        "name" => "Rework",
        "responsible" => %{"person" => "ana"},
        "closes" => "The offer fixed and sent",
        "workTitle" => "Rework the offer for {case}",
        "blockedExit" => "Review"
      }
    ]

    many(
      "Workflows: the phases an area follows, one template per area, approved by its owner.",
      "action",
      [
        act(
          "create",
          "Propose the workflow of an area that has none. It is pending until the owner approves its version with decide (id wfv_…).",
          ~w(action requestId area name phases),
          ~w(description notifies),
          %{
            "action" => "create",
            "requestId" => rid(),
            "area" => "sales",
            "name" => "Proposals",
            "phases" => phases
          }
        ),
        act(
          "get",
          "One workflow, by id or by area: the approved version and, for who wrote it or approves, the one that waits.",
          ~w(action),
          ~w(id area),
          %{"action" => "get", "area" => "sales"}
        ),
        act(
          "list",
          "The workflows of the areas you see.",
          ["action"],
          ~w(area archived),
          %{"action" => "list"}
        ),
        act(
          "update",
          "Propose a new version: send what changes. phases replaces the whole list. The approved one rules until the owner approves.",
          ~w(action requestId id),
          ~w(name description phases notifies),
          %{
            "action" => "update",
            "requestId" => rid(),
            "id" => "workflow_<id>",
            "phases" => phases
          }
        ),
        act(
          "archive",
          "The owner of the area puts the workflow away, with a reason. The area is free for another one.",
          ~w(action requestId id reason),
          [],
          %{
            "action" => "archive",
            "requestId" => rid(),
            "id" => "workflow_<id>",
            "reason" => "We work differently now."
          }
        ),
        act(
          "systems",
          "The external systems a workflow of this area may tell, by id and name. notifies of create and update names them " <>
            "([{system, events: [{event, phases}]}], the case.* and work.* events): when one happens in a case, the system " <>
            "gets the case as its areas let it be read. The administrators register the systems.",
          ~w(action area),
          [],
          %{"action" => "systems", "area" => "sales"}
        ),
        act(
          "case-start",
          "Start a case on the approved workflow of an area (area or id): it creates the work of the first phase. {case} in the titles is its name.",
          ~w(action requestId name),
          ~w(area id),
          %{"action" => "case-start", "requestId" => rid(), "area" => "sales", "name" => "Acme"}
        ),
        act(
          "case-get",
          "One case: every phase it reached, its work, who has it, who closed and approved it and how long it took, " <>
            "and what hangs from it that you see, with its title and, for works and gaps, its state, only of the types your key may read.",
          ~w(action id),
          [],
          %{"action" => "case-get", "id" => "case_<id>"}
        ),
        act(
          "case-search",
          "The cases of the areas you see, newest first.",
          ["action"],
          ~w(area id states text limit cursor),
          %{"action" => "case-search", "states" => ["open"]}
        ),
        act(
          "status",
          "Where the cases of each workflow stand: open, done, cancelled, stalled and the open ones by phase. For where they lose their time, phase-times.",
          ["action"],
          ~w(area),
          %{"action" => "status"}
        ),
        act(
          "case-attach",
          "Hang a claim, custody document, pointer, work, gap or entity you see from an open case. A merged entity hangs as the one that survived; a phase work of the case is already in it.",
          ~w(action requestId id target),
          [],
          %{
            "action" => "case-attach",
            "requestId" => rid(),
            "id" => "case_<id>",
            "target" => %{"type" => "claim", "id" => "claim_<id>"}
          }
        ),
        act(
          "case-detach",
          "Take one thing off an open case: who hung it or who decides in the area. The history and CaseDetached keep the step, and it may be hung again.",
          ~w(action requestId id target),
          [],
          %{
            "action" => "case-detach",
            "requestId" => rid(),
            "id" => "case_<id>",
            "target" => %{"type" => "work", "id" => "work_<id>"}
          }
        ),
        act(
          "case-resume",
          "Who decides in the area puts a stuck case back to work (stalled, or its phase work closed rejected or obsolete): a new work for the phase, with its handoff.",
          ~w(action requestId id),
          [],
          %{"action" => "case-resume", "requestId" => rid(), "id" => "case_<id>"}
        ),
        act(
          "case-resend",
          "Who decides in the area asks the external system of the current phase of a case again: its notice goes with a new code and the earlier one ends. For a phase a system did not answer.",
          ~w(action requestId id),
          [],
          %{"action" => "case-resend", "requestId" => rid(), "id" => "case_<id>"}
        ),
        act(
          "case-upgrade",
          "Who decides in the area moves an open case (id), or every open case of a workflow (workflowId), to the approved version, keeping its phase, work and history. phase (only with id) names the equivalent of a phase that is gone; dryRun answers without writing.",
          ~w(action requestId),
          ~w(id workflowId phase dryRun),
          %{
            "action" => "case-upgrade",
            "requestId" => rid(),
            "workflowId" => "workflow_<id>",
            "dryRun" => true
          }
        ),
        act(
          "case-cancel",
          "Who started the case or the owner of the area ends it, with a reason: its open works are closed.",
          ~w(action requestId id reason),
          [],
          %{
            "action" => "case-cancel",
            "requestId" => rid(),
            "id" => "case_<id>",
            "reason" => "The client left."
          }
        ),
        act(
          "phase-times",
          "Where the cases of one workflow (id or area) lose their time, by phase. since and until (ISO 8601, both " <>
            "included; default the last 90 days) take a visit of a phase by when it ended and a case by when it " <>
            "ended; open ones count whatever the period. version: only the cases on that approved version. For " <>
            "where the cases are now, status.",
          ["action"],
          ~w(id area since until version),
          %{"action" => "phase-times", "area" => "sales", "since" => "2027-01-01T00:00:00Z"}
        ),
        act(
          "diagram",
          "A PNG of the approved version of a workflow (id or area), drawn from the live data, and a url that draws it again for 5 minutes. language: en (default) or es.",
          ["action"],
          ~w(id area language),
          %{"action" => "diagram", "area" => "sales", "language" => "es"}
        ),
        act(
          "case-diagram",
          "A PNG of a case on the version it follows: the current phase, who closed each one and how long it took, and the attachments you see. With a url, as diagram.",
          ~w(action id),
          ~w(language),
          %{"action" => "case-diagram", "id" => "case_<id>"}
        ),
        act(
          "subscribe",
          "Your person is told by e-mail what happens to a workflow (area or id): the events listed, each optionally only in some phases and with its own title and body. Again adds events and replaces those repeated.",
          ~w(action requestId events),
          ~w(area id),
          %{
            "action" => "subscribe",
            "requestId" => rid(),
            "area" => "sales",
            "events" => [
              %{
                "event" => "case.blocked",
                "title" => "URGENT: {{case.name}} blocked at {{phase}}",
                "body" => "{{reason}}\nBy {{actor}}, {{date}}\n{{link}}"
              },
              %{"event" => "case.advanced", "phases" => ["Review"]},
              %{"event" => "case.finished"}
            ]
          }
        ),
        act(
          "subscriptions",
          "The workflow subscriptions of your person.",
          ["action"],
          [],
          %{"action" => "subscriptions"}
        ),
        act(
          "subscription",
          "One of them: its events, with gonePhases for those a later version no longer has. With requestId and events it replaces the whole list.",
          ~w(action id),
          ~w(requestId events),
          %{"action" => "subscription", "id" => "wfsub_<id>"}
        ),
        act(
          "unsubscribe",
          "End a subscription; what waited to be sent is forgotten.",
          ~w(action requestId id),
          [],
          %{"action" => "unsubscribe", "requestId" => rid(), "id" => "wfsub_<id>"}
        )
      ],
      rules:
        [
          "One workflow per area: two ways of working are two subareas.",
          "The first phase is where a case starts; every phase is reached from it.",
          "No loops: next and branches only go on. Only a blockedExit may go back to an earlier phase.",
          "A phase has next or branches, not both; neither ends the workflow. branches is one yes and one no.",
          "responsible is exactly one of person, agentOf (both a person of the network), role (a role of the network) or system (an external system available in the area, as systems lists them).",
          "A phase of a system is not assigned to anybody: the system is told when the case reaches it, with temporary links to add a note, close the work or say it is blocked. Its work starts when that notice is delivered. blockedHandoff is never a system.",
          "The owner approves or rejects a version with decide, ids [\"wfv_<id>\"], one by one; reject needs a reason.",
          "Only one version waits at a time.",
          "A workflow of an area you do not see does not exist for you.",
          "A case follows the version it was born with until case-upgrade moves it; behind: true in case-get and case-search, and behind in status, say which are not on the approved one. Close each phase with work close (branch yes or no where it asks); rejected or obsolete leaves the case on that phase.",
          "A phase with requiresApproval closes only with a key that holds knowledge.claim.decide.",
          "expectedTime counts from when the work is taken. A late work is more urgent in pending and its case is delayed; onOverdue reopen (role phases) also returns it to open.",
          "Blocking a phase work (work update state blocked, with reason) takes its blockedExit (the blocked work closes as obsolete and the target phase gets a work; decide too if it requires approval) or sends its blockedHandoff (the work stays blocked); with neither, the work stays blocked and the owner of the area is told.",
          "If the next responsible cannot see the area, the case is stalled and the owner of the area is told.",
          "phase-times measures the process: it is not for judging anybody, more so when one person answers for a whole phase. It shows no person, role, key, case or work, and has no filter by them.",
          "phase-times figures: visits are the times a phase ended done or by its blocked exit (again: a second visit or later), with blocked and late ones; open, rejected, obsolete and cancelled stay apart. Times are seconds of calendar time, nights and weekends included. median (from 5) and p90 (from 10) are nearest rank: of n times in order, the one at position ceil(p x n / 100), so for an even count the median is the lower of the two middle times; the open ones have no minimum, one is enough for their median and oldest. waiting, inProgress and blocked medians are over the visits whose work was taken (untaken: closed without; unknown: the work or its history does not tell); each is its own median, so they need not add up to the total. Phases go by name across versions, gone ones last. Beyond 2000 cases it is refused, every open case counting whatever the period: ask for a shorter period or one version.",
          "A stuck case is resumed with case-resume or cancelled; pending lists it (type case) to who decides in the area. case-resume checks the responsible again (responsible_unavailable while there is nobody) and answers alreadyResumed when another resume opened the work. It keeps the version and the responsible of the case: if that person left for good, approve a version that names another and move the case with case-upgrade.",
          "A phase with responsible {system} is done by that external system: the notice gives it links to add a note, close the work or say it is blocked, with a code worth 7 days from the first delivery. The work has nobody assigned; the owner of the area can always close, block or give it, is sent a handoff when the notice is not delivered in 48 hours or the code ends with the work open, and asks again with case-resend.",
          "case-upgrade moves a case to the approved version, also of an archived workflow, never back. The work under way keeps its title, description, acceptance and expected time, so it may carry a text of the earlier version and is closed with the rules of the new one: the answer names it (workId). Only a work still open, that nobody took or reassigned by hand, goes to the new responsible, with its handoff (handedTo); if nobody can do the phase the case is refused (responsible_unavailable).",
          "A phase gone from the new version refuses the case (phase_gone): give phase with its equivalent. For a workflow, each case answers upgraded, already_current or refused with its error; one refused stops no other; at most 100 a call, oldest first, and left says how many remain. A done or cancelled case cannot be upgraded.",
          "case-start, case-attach, case-detach, case-resume, case-resend, case-upgrade and case-cancel need knowledge.work.write; case-get, case-search, status and phase-times need knowledge.work.read.",
          "case-get titles by type need: claim knowledge.claim.read, document knowledge.document.read, pointer knowledge.pointer.read, work knowledge.work.read, gap knowledge.claim.explore, entity knowledge.entity.read. Without it the attachment keeps type and id.",
          "Hidden and missing targets answer the same link_not_found. At most 100 things hang from a case."
        ] ++ follow_rules() ++ event_rules(),
      errors: [
        {"Approving with workflow", "The owner uses decide with ids [\"wfv_<id>\"]."},
        {"Sending one phase to update", "phases is the whole list."}
      ],
      see_also: ["decide", "work", "pending"]
    )
  end

  defp follow_rules do
    [
      "subscribe is for people, by e-mail. It is not the subscribe tool (that one follows knowledge: " <>
        "claims, areas, questions; this one follows cases) nor the MCP event knowledge.workflow (for agents).",
      "A subscription is always your person's own, one per workflow, with no end date: it ends when they " <>
        "leave the network or no longer see the area, or when the workflow is archived and none of its " <>
        "cases is open. It needs knowledge.workflow.read, knowledge.work.read and knowledge.claim.subscribe.",
      "The mail says the names of the workflow and the case, the phase, who has it, who did it and the " <>
        "reason, with a link; never descriptions of works. mail: false says that nothing will be sent.",
      "title (up to 200 characters) and body (up to 4000) make the mail of that event your own: plain " <>
        "text with fields in double braces, such as {{case.name}}, replaced once. Each event takes only " <>
        "its own fields, listed below; one with nothing to say when sending is left blank. A filter: " <>
        ~s({"event": "case.advanced", "phases": ["Review"]}.),
      "An event with its own title or body goes in its own mail; the rest are grouped. At most 30 mails " <>
        "per person, network and hour: above that, what waits comes grouped in one default mail that says so.",
      "The mail of case.finished carries the summary of the case, as your person sees it then.",
      "To stop them: every mail has a link per subscription, whose page asks to confirm (no sign-in " <>
        "needed), or use unsubscribe.",
      "phases takes names of the approved version. The events:"
    ] ++
      for(
        %{name: name, phases?: phases?, fields: fields} <- Events.all(),
        do:
          "#{name} (#{if phases?, do: "takes phases", else: "no phases"}): " <>
            "#{Map.fetch!(@moments, name)}. Fields: #{Enum.map_join(fields, ", ", &braces/1)}"
      ) ++
      for(field <- Template.fields(), do: "#{braces(field)}: #{Map.fetch!(@fields, field)}.")
  end

  defp braces(field), do: "{{#{field}}}"

  # an external system and what it is told (ADR-142): events of cases and works, each of every phase or some
  defp notify_entry do
    obj(
      %{
        system: Map.put(id(), :description, "An id of systems, extsys_…."),
        events:
          list(obj(%{event: str(%{maxLength: 40}), phases: list(text(100), 30)}, ["event"]), 20)
          |> Map.put(:description, "The case.* and work.* events of help.")
      },
      ["system", "events"]
    )
  end

  defp follow_entry do
    obj(
      %{
        event: str(%{maxLength: 40}),
        phases: list(text(100), 30),
        title:
          Map.put(
            str(%{maxLength: 200}),
            :description,
            "Own subject of the mail of this event, with {{fields}}. help lists them."
          ),
        body:
          Map.put(
            str(%{maxLength: 4000}),
            :description,
            "Own text of the mail of this event, plain text with {{fields}}."
          )
      },
      ["event"]
    )
  end

  defp event_rules do
    [
      "To be told instead of asking again, follow the MCP event knowledge.workflow (events/subscribe with a " <>
        "callback, events/stream or events/poll) with exactly one of area (its workflow and every case) or " <>
        "case (that case only). It needs knowledge.workflow.read and knowledge.work.read, and the area must " <>
        "be one you see. Each event has type, area, workflow, case, phase (the name of the phase) and " <>
        "summary, without what does not apply: never the name of a case, a reason or another text; read " <>
        "them with case-get.",
      "A phase work closed rejected or obsolete leaves its case on the phase and sends no event here; " <>
        "knowledge.work tells of the works."
    ] ++
      for(
        type <- ListEvents.workflow_types(),
        do: "#{type}: #{Map.fetch!(@changes, type)}."
      )
  end

  defp workflow_phase do
    obj(%{
      name: Map.put(text(100), :description, "Unique in the workflow: others point at it."),
      responsible:
        obj(%{person: id(), agentOf: id(), role: id(), system: id(), name: text(200)})
        |> Map.put(
          :description,
          "Exactly one: person (actor id), agentOf (an agent of that person), role (role:<slug>) or " <>
            "system (an id of systems, extsys_…: an external system does the phase). name is what get " <>
            "answers beside system, and is not read."
        ),
      closes: Map.put(text(2000), :description, "What the phase asks to close."),
      workTitle: Map.put(text(200), :description, "Template of the title of the work."),
      workDescription:
        Map.put(text(4000), :description, "Template of the description of the work."),
      next: Map.put(text(100), :description, "Name of the next phase. Not with branches."),
      branches: %{
        type: "array",
        description:
          "A yes/no question instead of next: one branch with answer yes and one with answer no; without to, the workflow ends there.",
        items: obj(%{answer: enum(~w(yes no)), to: text(100)})
      },
      expectedTime:
        Map.put(
          text(20),
          :description,
          "ISO 8601 date duration, e.g. P2D or P1W, counted from when the work is taken."
        ),
      onOverdue:
        Map.put(
          enum(~w(notify reopen)),
          :description,
          "With expectedTime, what a late work gets: notify (default), or reopen, only for a role phase, to give it back to the role."
        ),
      blockedExit:
        Map.put(
          text(100),
          :description,
          "Name of the phase it goes to when blocked: a rescue phase or an earlier one. The only way back."
        ),
      blockedHandoff:
        obj(%{person: id(), role: id()})
        |> Map.put(
          :description,
          "Instead of blockedExit: exactly one person or role that gets a handoff when the phase is blocked."
        ),
      requiresApproval: bool()
    })
  end
end
