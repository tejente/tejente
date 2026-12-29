defmodule TejenteWeb.Mcp.Definitions.Decide do
  @moduledoc "The `decide` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        ids: list(id(), 100) |> Map.put(:minItems, 1),
        except: ids(100),
        action: enum(~w(approve reject renew archive merge close_gap undo)),
        reason: text(2000),
        channel:
          enum(~w(stable beta))
          |> Map.put(
            :description,
            "Approving a skill version: stable (default, for everyone who sees the area) or beta (only for who asks for it)."
          ),
        level:
          enum(~w(optional recommended required))
          |> Map.put(
            :description,
            "Approving a skill version: how much the owner wants it installed. Required is shown and followed, never imposed."
          ),
        audience:
          obj(%{roles: list(str(), 50), people: list(str(), 50)})
          |> Map.put(
            :description,
            "Approving a skill version: who the skill is for. Without it, every agent with access to the area."
          ),
        deadline:
          str(%{
            description:
              "Approving a version of a required skill: the day (YYYY-MM-DD, today or later) by which agents should carry it. It only points and warns, nothing is blocked. Not for optional or recommended skills."
          }),
        validUntil: date(),
        closeReason: enum(~w(not_applicable live_data not_covered duplicate)),
        pointer: id(),
        mergeInto: id(),
        dropLinks:
          list(id(), 3)
          |> Map.put(
            :description,
            "With action approve and a single id: the claims whose suggested link to this proposal you do not want; they are dropped, then the proposal is approved."
          ),
        dryRun:
          bool()
          |> Map.put(
            :description,
            "Simulate the decision on claims, disputes or gaps: it says what it would do and changes nothing. Not with dropLinks."
          )
      },
      ["requestId", "ids", "action"]
    )
  end

  def description do
    "As an owner (or with a delegation): approve, reject, renew, archive or merge claims, resolve disputes (approve = the claim stands, archive = the dispute is right) and close gaps, undo an archive or a rejection taken by mistake (action undo, with a reason), and approve or reject (with a reason) a skill version, whose id is skillv_… (see explore to_review, skillVersions; download it for review with the skill tool first), a pointer (pointer_…), a workflow version (wfv_…, one by one; read it with the workflow tool, get), an access request (areq_…, one by one: approve, with validUntil for temporary access, or reject with a reason; see explore to_review, access) or a change of the instructions of one (ptrr_…; see explore to_review, pointers and pointerRevisions; read it with the pointer tool, get). ids is a list of ids, e.g. [\"claim_…\"]: to decide one, a list of one. Approving several at once only takes new claims nothing depends on: approve a change, a move, a dispute, a skill version, a pointer, a workflow version, an access request or a change of a pointer's instructions one by one, or the whole batch is refused. Approving a skill version sends a handoff from the network (not from you, and it does not use your handoff limit) to each agent on an older one; any that fail (for example a person who no longer sees the area) are listed in effects and are not retried by themselves: the approval stands and the sending can be run again safely. See explore to_review, where each proposal lists its suggested links; to approve a proposal without some of them pass dropLinks (the ids they point to) with a single id: the links are dropped first and stay dropped if the approval is then refused. Ask the person before deciding in their name. With dryRun: true, on claims, disputes and gaps only, nothing is decided: the answer says what deciding would do (dryRun: true), so you can tell your person first and ask; needsReason means that deciding will need a reason. Several ids are simulated each one alone on the present state, not one after another. effects names only what you can see; byArea counts the claims reached in each area, and notice reminds that there may be others."
  end

  def help do
    many(
      "Decide, as an owner or delegate, on claims, proposals, disputes, gaps, skill versions, workflow versions and access requests.",
      "action",
      [
        decide(
          "approve",
          "Publish a proposal, approve a skill version, or keep a disputed claim.",
          ~w(dropLinks reason validUntil channel level audience deadline)
        ),
        decide("reject", "Refuse a proposal or a skill version.", ~w(reason)),
        decide("renew", "Extend the validity of claims.", ~w(validUntil)),
        decide("archive", "Retire claims; on a dispute, agree with it.", ~w(reason)),
        decide("merge", "Merge claims into one.", ~w(mergeInto)),
        decide("close_gap", "Close gaps.", ~w(closeReason pointer)),
        decide("undo", "Take back an archive or a rejection of the last 7 days.", ~w(reason))
      ],
      rules: [
        "ids is always a list, also for one.",
        "dryRun true simulates a decision on claims, disputes or gaps: same checks and permissions, nothing written, and the same requestId decides afterwards. Each id is simulated alone on the present state. Without the reason of a reject or an archive it still runs and says needsReason. Other targets answer invalid_input, and so does dryRun with dropLinks.",
        "A workflow version (wfv_<id>) is approved or rejected one by one: read it with workflow get first.",
        "An access request (areq_<id>) is approved or rejected alone, never in a batch: approve takes validUntil (without it the end asked rules, and with none the access has no end), reject needs a reason. You cannot decide your own.",
        "Ask the person before deciding in their name.",
        "undo takes the claim ids and a reason: for each it takes back its last decision, when it was an archive or a rejection of at most 7 days ago, whoever took it, and it needs the permission to archive or to reject in that area now. An archived claim keeps its id, text and links, is searched again and may come back suspect if what it depends on changed meanwhile; its dependents drop that cause. A rejected proposal waits for its owner again and takes back the gaps that are still free; effects says which do not return. It refuses, writing nothing, a merged claim, an absorbed change, an upheld dispute, what was decided before undo existed (nothing_to_undo, undo_not_possible, undo_expired), and with the network's AI stopped it cannot restore an archive. An undo is not undone: archive or reject again.",
        "Read what is pending with explore mode to_review.",
        "A skill version (skillv_<id>) is approved or rejected one by one: download it for review with the skill tool first. Approving sends update handoffs as the network (not as you, with no hourly limit, and they cannot be answered); any that fail are listed in effects and not retried by themselves; running the sending again is safe. Approving also takes channel (stable or beta), level, audience and, for a required skill, deadline (YYYY-MM-DD): it points and warns, nothing is blocked."
      ],
      errors: [{"Sending claimId or id", "ids is a list of claim ids."}],
      see_also: ["explore", "get_claim"]
    )
  end

  defp decide(action, does, optional) do
    act(action, does, ~w(requestId ids action), ["except", "dryRun" | optional], %{
      "requestId" => rid(),
      "ids" => [claim()],
      "action" => action
    })
  end
end
