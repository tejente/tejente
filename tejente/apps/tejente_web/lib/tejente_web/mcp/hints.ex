defmodule TejenteWeb.Mcp.Hints do
  @moduledoc """
  The sentence a model needs and no generic rule can write (ADR-049): which field it meant when it
  used the name of another tool's field, and where the value it tried actually lives.

  Every phrase is written to be read by the model that made the call, in the terms of the tool, and
  names the field, so it cannot be confused with another answer.
  """

  @unknown %{
    member: %{
      "password" =>
        "password is not a field of member: the server makes the temporary password (create, reset_password)"
    },
    agent_key: %{
      "keyId" => "keyId is not a field of agent_key: the agent goes in id",
      "agentId" => "agentId is not a field of agent_key: the agent goes in id"
    },
    paths: %{
      "id" =>
        "id is not a field of paths: a path goes from one claim to another, send from and to",
      "maxDepth" => "maxDepth is not a field of paths: the longest path goes in depth"
    },
    neighbours: %{
      "claimId" => "claimId is not a field of neighbours: the claim goes in id"
    },
    decide: %{
      "claimId" =>
        "claimId is not a field of decide: ids is a list of claim ids, e.g. [\"claim_…\"]: for one claim, a list of one",
      "claimIds" =>
        "claimIds is not a field of decide: ids is a list of claim ids, e.g. [\"claim_…\"]",
      "id" => "id is not a field of decide: ids is a list of claim ids, e.g. [\"claim_…\"]",
      "state" =>
        "state is not a field of decide: action is what to do: approve, reject, renew, archive, merge, close_gap or undo"
    },
    update_gap: %{
      "claimId" =>
        "update_gap acts on gaps, not claims: ids is a list of gap ids, e.g. [\"gap_…\"]",
      "gapId" => "gapId is not a field of update_gap: ids is a list of gap ids, e.g. [\"gap_…\"]",
      "id" => "id is not a field of update_gap: ids is a list of gap ids, e.g. [\"gap_…\"]"
    },
    link: %{
      "kind" =>
        "kind is not a field of link: link takes type, one of depends_on, uses or applies",
      "relation" =>
        "relation is not a field of link: link takes type, one of depends_on, uses or applies"
    },
    list_claims: %{
      "state" => "state is not a field of list_claims: states is a list, e.g. [\"active\"]",
      "status" => "status is not a field of list_claims: states is a list, e.g. [\"active\"]",
      "claimState" =>
        "claimState is not a field of list_claims: states is a list, e.g. [\"active\"]"
    },
    search: %{
      "state" => "state is not a field of search: states is a list, e.g. [\"active\"]",
      "query" => "query is not a field of search: the question goes in question"
    },
    subscribe: %{
      "claim" =>
        "claim is not a field of subscribe: follow a target, {\"claim\": \"claim_…\"} or {\"area\": \"general\"}",
      "area" =>
        "area is not a field of subscribe: follow a target, {\"claim\": \"claim_…\"} or {\"area\": \"general\"}"
    },
    access: %{
      "areaId" => "areaId is not a field of access: the area goes in area",
      "validUntil" =>
        "validUntil is not a field of access: ask with until; the owner sets validUntil in decide",
      "approve" =>
        "approve is not a field of access: the owner decides with decide, ids [\"areq_…\"]"
    },
    role: %{
      "roleId" => "roleId is not a field of role: the role goes in id",
      "areas" => "areas is not a field of role: matrix (create) or set and unset (update)",
      "level" => "level is not a field of role: it goes inside matrix or set, with its area",
      "memberId" => "memberId is not a field of role: the member goes in actorId",
      "subject" => "subject is not a field of role: the member goes in actorId",
      "who" => "who is not a field of role: the member goes in actorId",
      "kind" =>
        "kind is not a field of role: say change (update_role, grant_role, revoke_role or archive_role)"
    },
    pending: %{
      "type" => "type is not a field of pending: types is a list, e.g. [\"handoff\"]",
      "areas" => "areas is not a field of pending: area takes one area id",
      "nextCursor" => "nextCursor is not a field of pending: send its value as cursor",
      "pendingOnly" => "pendingOnly is not a field of pending: everything it lists is pending"
    },
    custody: %{
      "id" => "id is not a field of custody: documentId is the document",
      "filename" => "filename is not a field of custody: name is the file name, e.g. plan.md"
    },
    ingest: %{
      "id" => "id is not a field of ingest: documentId is a document kept with custody"
    },
    work: %{
      "workId" => "workId is not a field of work: id names the work",
      "status" =>
        "status is not a field of work: the field is state (open, in_progress, blocked), or outcome to close",
      "assigned" => "assigned is not a field of work: send assignees (create) or assign (update)"
    },
    entity: %{
      "entityId" => "entityId is not a field of entity: id names the entity",
      "entity" => "entity is not a field of entity: the entity is called name, in an area",
      "typeName" =>
        "typeName is not a field of entity: the type is type, the name of a declared type",
      "kind" =>
        "kind is only for entity types declare: an entity has the kind of its type, say type",
      "externalID" => "externalID is not a field of entity: it is externalId",
      "email" =>
        "email is not a field of entity: an entity keeps no contact data, it lives in its own system",
      "phone" =>
        "phone is not a field of entity: an entity keeps no contact data, it lives in its own system",
      "url" =>
        "url is not a field of entity: an administrator of the network sets the connection of a system in Settings > External systems",
      "webhookUrl" =>
        "webhookUrl is not a field of entity: an administrator of the network sets the connection of a system in Settings > External systems",
      "trusted" =>
        "trusted is not a field of entity: an administrator of the network sets the connection of a system in Settings > External systems",
      "targetId" => "targetId is not a field of entity: target is the claim_, work_ or gap_ id",
      "claimId" => "claimId is not a field of entity: target is the claim_, work_ or gap_ id",
      "workId" => "workId is not a field of entity: target is the claim_, work_ or gap_ id",
      "gapId" => "gapId is not a field of entity: target is the claim_, work_ or gap_ id",
      "fromId" => "fromId is not a field of entity: from is the entity that is absorbed",
      "intoId" => "intoId is not a field of entity: into is the entity that survives",
      "mergeInto" =>
        "mergeInto is not a field of entity: merge takes from (absorbed) and into (survives)",
      "dry_run" => "dry_run is not a field of entity: it is dryRun"
    },
    pointer: %{
      "pointerId" => "pointerId is not a field of pointer: id names the pointer",
      "entity" => "entity is not a field of pointer: the entity it points at is destination",
      "entityId" => "entityId is not a field of pointer: the entity it points at is destination",
      "url" => "url is not a field of pointer: a URL or a path goes in locator",
      "instructions" =>
        "instructions is not a field of pointer: send the ones you mean: mcp, locator, tool, params, skill, procedure, accessNote or contact",
      "password" =>
        "password is not a field of pointer: never send secrets. Say with which account one gets in, in accessNote",
      "token" =>
        "token is not a field of pointer: never send secrets. Say with which account one gets in, in accessNote",
      "revision" =>
        "revision is not a field of pointer: revise proposes new instructions; the owner decides it with decide, ids [\"ptrr_…\"]",
      "approve" =>
        "approve is not a field of pointer: the owner decides with the decide tool, ids [\"pointer_…\"] or [\"ptrr_…\"]",
      "email" =>
        "email is not a field of pointer: the e-mail of an external person goes in contact",
      "dryRun" => "dryRun is not a field of pointer: create proposes, the owner decides"
    },
    skill: %{
      "skill" => "skill is not a field of skill: the skill is called name, in an area",
      "skillId" => "skillId is not a field of skill: id names the skill",
      "versionId" =>
        "versionId is not a field of skill: version is the semantic version, e.g. 1.2.0",
      "package" =>
        "package is not a field of skill: send file (name, mediaType, content in base64) or text",
      "changelog" => "changelog is not a field of skill: the change notes go in notes",
      "approve" =>
        "approve is not a field of skill: the owner decides with the decide tool, ids [\"skillv_…\"]",
      "hash" => "hash is not a field of skill: send sha256, as sha256:<64 hex characters>",
      "installed" =>
        "installed is not a field of skill: report says what you carry, with version",
      "test" =>
        "test is not a field of skill: a version downloaded to review is reported with trial: true",
      "deadline" =>
        "deadline is not a field of skill: the owner sets it when approving, with decide (deadline YYYY-MM-DD, required skills only)",
      "requires" =>
        "requires is not a field of skill: it goes inside compatibility, e.g. compatibility: {requires: [\"python3\"]}",
      "capabilities" =>
        "capabilities is not a field of skill: say what you have with agent: {kind, has: [...]}",
      "delete" =>
        "delete is not a field of skill: the owner archives a skill (action archive), which keeps its versions and history"
    },
    handoff: %{
      "anchor" =>
        "anchor is not a field of handoff: send exactly one of claimId, documentId, gapId, workId or area",
      "claim" => "claim is not a field of handoff: the claim goes in claimId",
      "document" => "document is not a field of handoff: the document goes in documentId",
      "gap" => "gap is not a field of handoff: the gap goes in gapId",
      "work" => "work is not a field of handoff: the work goes in workId",
      "replaces" =>
        "replaces is not a field of handoff: the earlier handoff you replace goes in supersedes",
      "supersede" =>
        "supersede is not a field of handoff: the earlier handoff you replace goes in supersedes"
    },
    history: %{
      "ids" => "ids is not a field of history: history takes exactly one of id or area"
    },
    catch_up: %{
      "from" => "from is not a field of catch_up: the date goes in since",
      "until" => "until is not a field of catch_up: it tells what changed from since up to now",
      "areas" => "areas is not a field of catch_up: one area goes in area"
    },
    propose: %{
      "claimId" =>
        "claimId is not a field of propose: a change goes in about, about: \"claim_…\"",
      "title" => "title is not a field of propose: the knowledge goes in text"
    },
    manage_areas: %{
      "name" => "name is not a field of manage_areas: the id is the name of an area",
      "level" =>
        "level is not a field of manage_areas: the visibility of an area is visibility (invisible, discoverable or open), in update, alone in the call",
      "visibilityLevel" =>
        "visibilityLevel is not a field of manage_areas: it is visibility (invisible, discoverable or open)"
    },
    report_gap: %{
      "area" =>
        "area is not a field of report_gap: the area it belongs to goes in suggestedArea (an area of `doors` in the answer of a search is accepted)"
    }
  }

  # A field of the tool that the called action does not use (IE7), by tool, action and field.
  @instruction "an instruction of the pointer: update changes name and description; use revise to " <>
                 "propose new instructions, which the owner approves."

  @foreign Map.merge(
             %{
               {:work, "search", "state"} =>
                 "search filters with states, a list, e.g. [\"blocked\"]; state changes a work with update."
             },
             Map.new(
               ~w(mcp locator tool params skill procedure accessNote contact),
               &{{:pointer, "update", &1}, @instruction}
             )
           )

  @missing %{
    secret: %{
      "action" => "action is request, list or cancel: a secret is never sent or read through it",
      "subject" => "what you ask for, one line, without the secret",
      "email" =>
        "the e-mail of the person who must paste it: this server sends mail and a PIN goes there",
      "secretId" => "secretId is the id secret list shows"
    },
    paths: %{
      "from" => "the claim that relies, \"claim_…\" (search or list_claims give it)",
      "to" => "the claim it relies on, \"claim_…\""
    },
    neighbours: %{"id" => "the claim in the centre, \"claim_…\" (search or list_claims give it)"},
    decide: %{
      "ids" => "send ids: [\"claim_…\"], a list; for one claim, a list of one",
      "action" => "say what to do: approve, reject, renew, archive, merge, close_gap or undo"
    },
    move_claim: %{
      "id" => "id is the claim to move, \"claim_…\"",
      "area" => "area is the destination area (list_areas gives them)",
      "reason" => "say why it moves"
    },
    expect_questions: %{
      "area" => "say which area should answer them",
      "questions" => "send questions: [\"…\"], a list of 1 to 20 questions"
    },
    update_gap: %{
      "ids" => "send ids: [\"gap_…\"], a list",
      "area" => "say which area owns it",
      "action" => "action is assign"
    },
    link: %{
      "type" => "type is depends_on, uses or applies",
      "from" => "from is the dependent node",
      "to" => "to is the claim it depends on"
    },
    propose: %{
      "text" => "the knowledge itself, one sentence",
      "source" => "where it comes from: source.location, e.g. drive://plan.md",
      "type" => "type is new, change, note, translation or pointer",
      "area" => "the area it belongs to (see list_areas)"
    },
    ingest: %{"area" => "the area the proposals go to"},
    dispute: %{
      "reason" => "why, in a sentence",
      "type" => "type is contradiction, doubtful or duplicate"
    },
    who_knows: %{
      "question" => "the topic or question you need somebody for"
    },
    report_gap: %{
      "question" => "the question the network cannot answer",
      "mayKnow" =>
        "mayKnow is up to 3 actorId of members who may know the answer (member list; who_knows prepares it)",
      "suggestedArea" =>
        "suggestedArea is the area the gap belongs to (list_areas, or an area of `doors` in the answer of a search)"
    },
    custody: %{
      "action" => "action is deposit, list, get, share or retire",
      "area" => "the area the document goes to (see list_areas)",
      "documentId" => "the document you deposited or were sent (see custody list)",
      "name" => "the file name, e.g. plan.md",
      "url" => "the web or application address to share, e.g. https://example.com/page",
      "size" => "the size of the file in bytes",
      "sha256" => "the sha256 of the file, as sha256:<64 hex characters>"
    },
    entity: %{
      "action" => "action is search, get, create, update, link, unlink, merge, delete or types",
      "op" => "op is list, declare or retire",
      "area" => "the area the entity is in (see list_areas)",
      "type" =>
        "the name of a type of that area (entity types, op list); the owner declares them",
      "name" => "what the thing is called, up to 200 characters",
      "kind" => "kind is generic, system, person or document",
      "id" => "id is entity_<id>, as search shows it",
      "target" => "target is the id of a claim, a work or a gap: claim_…, work_… or gap_…",
      "from" => "from is the entity that is absorbed: entity_<id>",
      "into" => "into is the entity that survives: entity_<id>",
      "reason" => "why, up to 1000 characters; merge and delete need it"
    },
    pointer: %{
      "action" =>
        "action is create, get, search, update, revise, link, unlink or retire, or verify",
      "outcome" => "ok (it still resolves) or broken (it does not: send also reason)",
      "target" => "the id of a claim or an entity: claim_… or entity_…",
      "useNote" =>
        "how that claim or entity uses the pointer, up to 1000 characters: the concrete criterion",
      "reason" => "why the pointer is retired, up to 1000 characters",
      "area" => "the area the pointer is in (see list_areas)",
      "name" => "what the pointer is called, up to 200 characters",
      "description" =>
        "what information lives there and for which questions it serves, up to 1000 characters",
      "destination" =>
        "the entity the pointer points at, entity_<id> (entity search gives it): its type says which instructions are needed",
      "id" => "id is pointer_<id>, as search shows it",
      "requestId" => "a new UUID for this call"
    },
    skill: %{
      "action" => "action is publish, list, get, install, report, retire, archive or reactivate",
      "area" => "the area the skill is in (see list_areas)",
      "reason" => "why the version is retired, up to 2000 characters",
      "requestId" => "a new UUID for this call",
      "name" => "the skill, a slug such as review-plans",
      "version" => "MAJOR.MINOR.PATCH, greater than every version published, e.g. 1.2.0"
    },
    handoff: %{
      "action" => "action is send, inbox, reply or ack",
      "to" => "to is role:<slug>, a member name, an actorId or an e-mail (see member list)",
      "text" => "text is the request itself, up to 2000 characters",
      "handoffId" => "handoffId comes from handoff inbox"
    },
    manage_areas: %{
      "action" => "action is list, create, update or retire",
      "visibility" =>
        "visibility is invisible, discoverable or open, alone in the call: it is what the area shows to whoever has no permission on it, and only the owner of the area or an admin of the network may set it"
    },
    role: %{
      "action" =>
        "action is list, get, create, update, archive, assign, unassign, effective or preview",
      "id" => "id is role:<slug>, as list shows it",
      "name" => "the name of the role, up to 60 characters: its id comes from it",
      "reason" => "why the role is archived or changed, up to 500 characters",
      "area" => "the id of an area (see list_areas or manage_areas list)",
      "level" => "level is read, propose, write, decide or owner",
      "actorId" =>
        "actorId is a member actor id (member list shows them), or your own API key id; effective defaults to you",
      "change" =>
        "change is update_role, grant_role, revoke_role or archive_role: what preview should simulate",
      "roles" => "roles is a list of role:<slug> ids from the catalog (role list or member list)",
      "set" => "set is a list of {area, level, visibility} entries (preview update_role)",
      "unset" =>
        "unset is a list of {area, what} entries, what level or visibility (preview update_role)"
    },
    member: %{
      "action" =>
        "action is list, get, invite, create, update, reset_password, remove, resend_invitation, revoke_invitation or settings",
      "reason" =>
        "reason says why, up to 500 characters; it is required to add role:admin through update"
    },
    admin_log: %{
      "action" => "action is list; the log cannot be written, edited or deleted",
      "limit" => "limit is 1 to 100",
      "event" =>
        "event is one of the names the log shows, such as member.removed or role.assigned"
    },
    agent_key: %{
      "action" => "action is list or revoke; there is no action to create a key",
      "id" => "id is the id of the agent, as agent_key list shows it",
      "kind" => "kind is key or connection, as agent_key list shows it",
      "confirm" => "confirm repeats the id of the agent"
    },
    listen: %{"action" => "action is install (first time) or start"},
    access: %{
      "action" =>
        "action is request, list, get, cancel or revoke; approving or rejecting is decide, ids [\"areq_…\"]",
      "area" =>
        "the area you see as a door (search shows it in doors, list_areas marks it discoverable)",
      "reason" => "what you need the access for (request), or why it is taken back (revoke)",
      "id" => "id is areq_<id>, as access list shows it"
    },
    explore: %{"mode" => "mode is answerable, likely_gaps, popular, for_me or to_review"}
  }

  # Every tool needs a `requestId` on a write, so it is said the same everywhere.
  @any %{
    "requestId" =>
      "a new unique value per intended action (e.g. a UUID); send the same one to retry"
  }

  @not_allowed %{
    list_claims: %{
      "states" =>
        "Proposals and rejected claims are not listed: read them with explore mode to_review."
    },
    search: %{
      "states" =>
        "Proposals and rejected claims are not listed: read them with explore mode to_review."
    }
  }

  @review_states ~w(proposed pending rejected)

  @doc "The way out for `field`, which belongs to another action than `action` of `tool`, or nil."
  @spec foreign(atom(), String.t() | nil, String.t()) :: String.t() | nil
  def foreign(tool, action, field), do: @foreign[{tool, action, field}]

  @doc "The phrase for an argument `key` that `tool` does not have."
  @spec unknown(atom(), String.t()) :: String.t() | nil
  def unknown(tool, key), do: get_in(@unknown, [tool, key])

  @doc "How to send a field `key` that `tool` needs and did not get."
  @spec missing(atom(), String.t()) :: String.t() | nil
  def missing(tool, key), do: get_in(@missing, [tool, key]) || Map.get(@any, key)

  @doc "Where the value goes, when `field` of `tool` does not take `value`."
  @spec not_allowed(atom(), String.t(), term()) :: String.t() | nil
  def not_allowed(tool, field, value) when value in @review_states,
    do: get_in(@not_allowed, [tool, field])

  def not_allowed(_tool, _field, _value), do: nil
end
