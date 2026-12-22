defmodule TejenteWeb.Mcp.Definitions.Role do
  @moduledoc "The `role` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    level = enum(~w(read propose write decide owner))
    visibility = enum(~w(invisible discoverable open))

    obj(
      %{
        action: enum(~w(list get create update archive assign unassign effective preview)),
        id: Map.put(id(), :description, "The role: role:<slug>."),
        actorId:
          Map.put(
            id(),
            :description,
            "assign, unassign: the member to change. effective: the member to explain (person or agent, or your own API key id); defaults to you. preview grant_role/revoke_role: the member to change."
          ),
        area:
          Map.put(
            id(),
            :description,
            "effective: one area; leave it out for every area you may see."
          ),
        change:
          Map.put(
            enum(~w(update_role grant_role revoke_role archive_role)),
            :description,
            "preview: the change to simulate without applying it."
          ),
        roles:
          list(str(), 20)
          |> Map.put(
            :description,
            "assign, unassign, preview grant_role/revoke_role: the roles to give or take away, role:<slug>."
          ),
        until:
          Map.put(
            date(),
            :description,
            "assign, preview grant_role: ISO 8601 date-time when the role ends (in the future). Leave it out and the role does not expire."
          ),
        name: %{type: "string", minLength: 1, maxLength: 60},
        description: %{type: "string", maxLength: 500},
        template:
          Map.put(
            enum(~w(admin member reader external_collaborator)),
            :description,
            "create: the birth template the role starts from."
          ),
        matrix:
          list(obj(%{area: id(), level: level}, ["area", "level"]), 200)
          |> Map.put(
            :description,
            "create: the level of the role in each area; an area left out is not granted."
          ),
        set:
          list(obj(%{area: id(), level: level, visibility: visibility}, ["area"]), 200)
          |> Map.put(
            :description,
            "update (also preview update_role): level of the role in an area, and/or the visibility of the area."
          ),
        unset:
          list(obj(%{area: id(), what: enum(~w(level visibility))}, ["area"]), 200)
          |> Map.put(
            :description,
            "update (also preview update_role): what to remove in an area: the role's level (default) or the visibility set."
          ),
        state: enum(~w(active archived)),
        limit: int(1, 100, %{description: "list and effective: default 20."}),
        cursor:
          Map.put(id(), :description, "list and effective: the nextCursor of the previous page."),
        reason:
          Map.put(
            text(500),
            :description,
            "archive: why. assign, unassign: why; required to grant role:admin."
          ),
        requestId:
          Map.put(
            request_id(),
            :description,
            "create, update: required. assign, unassign: repeat the same value to retry without doing it twice."
          )
      },
      ["action"]
    )
  end

  def description do
    "The roles of this network and what each may do in each area, as its admin; and why someone sees or " <>
      "can do something, and what a change would do before applying it. Actions: list " <>
      "(state filter; pages of 20, up to 100 with limit, with total and nextCursor), get (id: the card, its matrix, " <>
      "who holds it, the areas it owns and its history), create (requestId, name; optional " <>
      "description, template admin, member, reader or external_collaborator, and matrix [{area, " <>
      "level}]), update (requestId, id; name, description, set [{area, level, visibility}] and unset " <>
      "[{area, what}]), archive (id, reason: keeps the history; refused while somebody holds it or " <>
      "an area uses it), effective (actorId optional; area optional; limit up to 100 with nextCursor and " <>
      "total: per area level none/read/propose/write/decide/owner, visibility and why, with the role, " <>
      "its end date, inheritance and the API key limit; the admin may ask any member, a member only " <>
      "itself, an agent key also its own key; invisible areas are not named to a non-admin) and " <>
      "preview (change update_role with id and set/unset, grant_role or revoke_role with actorId and " <>
      "roles and optional until/reason, or archive_role with id: without applying it, gains, losses and " <>
      "locks with levels before and after by member and area; admin only). effective and preview read " <>
      "only, change nothing, emit no events and are audited as admin reads. Levels read, propose, write, " <>
      "decide, owner each include the ones before; without a level there is no access. Visibility of " <>
      "an area: invisible, discoverable (today the same as invisible) or open. assign (actorId, roles; " <>
      "optional until, a future date-time when the role ends, reason, required for role:admin, and " <>
      "requestId) gives catalog roles to a member without replacing the others, and unassign (actorId, " <>
      "roles; optional reason and requestId) takes them away; both need a key that may manage members " <>
      "and an admin, and never leave the network without an admin."
  end

  def help do
    many(
      "The roles of the network and what each may do in each area, as its admin.",
      "action",
      [
        act(
          "list",
          "The role cards, with people and areas.",
          ["action"],
          ~w(state limit cursor),
          %{
            "action" => "list",
            "state" => "active"
          }
        ),
        act("get", "One card with its matrix, holders and history.", ~w(action id), [], %{
          "action" => "get",
          "id" => "role:auditor"
        }),
        act(
          "create",
          "Add a role; its id is role:<slug> from the name and never changes.",
          ~w(action name requestId),
          ~w(description template matrix reason),
          %{
            "action" => "create",
            "requestId" => rid(),
            "name" => "Auditor",
            "template" => "reader",
            "matrix" => [%{"area" => "finance", "level" => "read"}]
          }
        ),
        act(
          "update",
          "Change the card, the levels of the role or the visibility of areas.",
          ~w(action id requestId),
          ~w(name description set unset reason),
          %{
            "action" => "update",
            "requestId" => rid(),
            "id" => "role:auditor",
            "set" => [%{"area" => "finance", "level" => "decide"}],
            "unset" => [%{"area" => "projects"}]
          }
        ),
        act("archive", "Retire a role, keeping its history.", ~w(action id reason), [], %{
          "action" => "archive",
          "id" => "role:auditor",
          "reason" => "The audit is over."
        }),
        act(
          "assign",
          "Give roles to a member, optionally until a date and with a reason (required for role:admin).",
          ~w(action actorId roles),
          ~w(until reason requestId),
          %{
            "action" => "assign",
            "actorId" => "ana",
            "roles" => ["role:reader"],
            "until" => "2027-03-31T00:00:00Z",
            "reason" => "Three-month consultancy",
            "requestId" => rid()
          }
        ),
        act(
          "unassign",
          "Take roles away from a member, with an optional reason.",
          ~w(action actorId roles),
          ~w(reason requestId),
          %{
            "action" => "unassign",
            "actorId" => "ana",
            "roles" => ["role:reader"],
            "reason" => "Consultancy ended",
            "requestId" => rid()
          }
        ),
        act(
          "effective",
          "What a member (person or agent) sees and may do in each area and why: level, visibility and explanation per layer (person, API key, intersection), end dates and inheritance. The admin may ask for any member; a member only itself (an agent key also its own key). Invisible areas are not named to a non-admin. Reads only: it changes nothing and is audited as an admin read.",
          ["action"],
          ~w(actorId area limit cursor),
          %{"action" => "effective", "actorId" => "ana"}
        ),
        act(
          "preview",
          "What a change would do without applying it: who gains and who loses access by member and area, with levels before and after, and the locks that would refuse it. Simulates update_role (matrix), grant_role, revoke_role or archive_role. An admin only. Reads only: it changes nothing and is audited as an admin read.",
          ~w(action change),
          ~w(id actorId roles until set unset reason),
          %{
            "action" => "preview",
            "change" => "update_role",
            "id" => "role:auditor",
            "set" => [%{"area" => "finance", "level" => "read"}]
          }
        )
      ],
      rules: [
        "Levels read, propose, write, decide, owner each include the ones before; without a level there is no access and there is no denial.",
        "Visibility invisible, discoverable (today the same as invisible) or open belongs to the area, for every role.",
        "What the area configuration gives (its owner, a role audience) is changed with manage_areas.",
        "decide and owner let people decide; agents decide only by delegation.",
        "A sub-area only restricts its parent: its level is never above the parent's and its visibility never more open. Without a cell of its own it inherits the parent's cells, unless it has a narrower audience or is invisible or discoverable.",
        "propose is needed to send something for review and write to leave it directly (an open area publishes only with write; otherwise it is queued). Who the area configuration lets in keeps writing; an agent's key without write capabilities only reads.",
        "assign and unassign add or take away single roles of a member without replacing the others; both need a key that may manage members and an admin of the network.",
        "assign and unassign are idempotent per requestId; a role already held is not granted twice.",
        "until is an optional future ISO 8601 date-time: at that instant the role stops applying by itself, with no sweep needed; the history closes as expired and the member is told.",
        "reason is optional for other roles (up to 500 characters) and mandatory to grant role:admin; who did it, when, why and until when stay in the history shown by get and by member list.",
        "role:admin is never left uncovered: unassigning it from the last active admin, taking it from oneself without another admin that outlasts it, or assigning it with an end date as the only admin is refused (last_admin).",
        "role:admin cannot be archived (admin_role_protected).",
        "role:member and role:reader cover every internal area for whoever holds them: granting one to an agent opens all internal areas to it, which internal alone does not.",
        "Startup questions: why does someone not see X? call effective with actorId; what happens if I remove this role or change this cell? call preview before applying, and apply only what is not in locks.",
        "effective and preview never write state or emit events: effective explains the current model, preview simulates a change on copies. Both are recorded as admin reads in the audit.",
        "preview with change update_role needs id and set/unset; grant_role needs actorId, roles and optional until/reason (reason is required for role:admin); revoke_role needs actorId and roles; archive_role needs id. Entries in gains and losses carry actorId, area, before and after levels; locks lists what would refuse the change."
      ],
      see_also: ["member", "manage_areas"]
    )
  end
end
