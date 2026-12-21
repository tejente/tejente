defmodule TejenteWeb.Mcp.Help.Catalog do
  @moduledoc """
  The words of `help` (ADR-053), one entry per tool: what no schema says. A tool without an entry
  fails a test, and so does an example its schema would refuse. A tool with a module in `Definitions`
  (ADR-096) has its entry there; the others are written here.
  """
  import TejenteWeb.Mcp.Definitions.Entry
  alias TejenteWeb.Mcp.Definitions

  @rid rid()

  @doc "The entry of every tool."
  @spec entries() :: %{atom() => map()}
  def entries do
    Definitions.modules()
    |> Map.new(fn {tool, definition} -> {tool, definition.help()} end)
    |> Map.merge(coordination())
    |> Map.merge(administration())
  end

  defp coordination do
    %{}
  end

  defp administration do
    %{
      role:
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
                "requestId" => @rid,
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
                "requestId" => @rid,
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
                "requestId" => @rid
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
                "requestId" => @rid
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
        ),
      manage_areas:
        many(
          "Configure the areas, as a network admin.",
          "action",
          [
            act("list", "The area tree and the roles.", ["action"], [], %{"action" => "list"}),
            act(
              "create",
              "Create an area.",
              ~w(action id owner),
              ~w(parent steward description policy version),
              %{"action" => "create", "id" => "finance", "owner" => "role:manager"}
            ),
            act(
              "update",
              "Change an area. With visibility, set what it shows to whoever has no permission on it: only the owner of the area (a person holding its owner role) or an admin of the network, and it travels alone in the call.",
              ~w(action areaId),
              ~w(owner steward description policy version visibility reason),
              %{"action" => "update", "areaId" => "finance", "description" => "Invoices."}
            ),
            act("retire", "Ask to retire an area.", ~w(action areaId confirm), [], %{
              "action" => "retire",
              "areaId" => "finance",
              "confirm" => "finance"
            })
          ],
          rules: [
            "confirm repeats the id of what you retire: it cannot be undone.",
            "visibility is invisible, discoverable or open: invisible means the area does not exist for who has no permission, discoverable means they are told it exists, who owns it and that there is knowledge about their question (never its content), open means they read it. A sub-area is never more open than its parent, and the change stays in the history (reason says why)."
          ]
        ),
      member:
        many(
          "The people and agents of the network: the directory for any member, their administration for an admin.",
          "action",
          [
            act(
              "list",
              "Name, actorId, kind, roles and agents of everyone, with the e-mail only if the network shows it. An admin also gets e-mails, the admin flag, joining dates, invitations, settings, the catalog and the assignment history (who granted, revoked or saw a role expire, when, why and until when).",
              ["action"],
              [],
              %{"action" => "list"}
            ),
            act(
              "get",
              "One member by actorId; an admin also gets e-mail, the admin flag, joining date, when each role ends and how many live agents (keys and connections) they have.",
              ~w(action actorId),
              [],
              %{"action" => "get", "actorId" => "ana"}
            ),
            act(
              "invite",
              "Invite somebody by e-mail (admin).",
              ~w(action email actorId),
              ~w(kind roles admin),
              %{"action" => "invite", "email" => "ana@example.com", "actorId" => "ana"}
            ),
            act(
              "create",
              "Create the account of a person without e-mail (admin). Returns a temporary password once, with until when it is valid; it must be changed at sign-in. An e-mail that already has an account only joins, with no password.",
              ~w(action email actorId requestId),
              ~w(kind roles admin),
              %{
                "action" => "create",
                "email" => "ana@example.com",
                "actorId" => "ana",
                "requestId" => "3f1c9b2e-create-ana"
              }
            ),
            act(
              "update",
              "Change a member (admin). A roles list replaces the current one; adding role:admin needs a reason (role assign is the preferred way).",
              ~w(action actorId),
              ~w(kind roles admin name reason),
              %{"action" => "update", "actorId" => "ana", "name" => "Ana"}
            ),
            act(
              "reset_password",
              "Give a member a new temporary password, returned once, and close their sessions (admin). revokeAgents also revokes their keys and connections.",
              ~w(action actorId confirm),
              ~w(revokeAgents),
              %{"action" => "reset_password", "actorId" => "ana", "confirm" => "ana"}
            ),
            act(
              "remove",
              "Remove a member (admin). Also revokes their keys and connections in this network.",
              ~w(action actorId confirm),
              [],
              %{
                "action" => "remove",
                "actorId" => "ana",
                "confirm" => "ana"
              }
            ),
            invitation("resend_invitation", "Send an invitation again (admin)."),
            invitation("revoke_invitation", "Revoke an invitation (admin)."),
            act(
              "settings",
              "Read or change what members see and receive (admin).",
              ["action"],
              ~w(showMemberEmails emailDocumentNotices),
              %{"action" => "settings"}
            )
          ],
          rules: [
            "list and get need the capability networks.member.read; the rest need networks.member.manage and an admin of the network.",
            "confirm repeats the actorId of who you remove or whose password you reset.",
            "Give the temporary password to its person once; it is not stored, so repeating create answers already_created: use reset_password only if a password created then was lost.",
            "reset_password is refused for your own account (own_account) and for one with a role on the instance (instance_account).",
            "A network admin cannot reset the password of a person who is also in another network (user_in_other_networks).",
            "Only roles of the catalog can be given to people and invitations: list shows the catalog; role create adds one first.",
            "To add or take away single roles use role assign and unassign.",
            "The network never loses its last admin (last_admin)."
          ],
          see_also: ["role", "manage_areas", "agent_key", "admin_log"]
        ),
      admin_log:
        many(
          "What was done to the people of the network, for its admin.",
          "action",
          [
            act(
              "list",
              "Entries newest first: at, by, event, on, reason and detail (ids only).",
              ["action"],
              ~w(actorId event from until cursor limit),
              %{"action" => "list"}
            )
          ],
          rules: [
            "It needs a key that may manage members (networks.member.manage) and an admin of the network.",
            "actorId finds what that member did and what was done to them.",
            "Invitations, accounts, changes, removals, settings, password resets, role assignments, expiries and revoked agents are recorded, from MCP and from the web.",
            "Refused calls and repeats that change nothing add no entry; reads are not recorded.",
            "Entries cannot be edited or deleted, and what happened before the log existed is not in it."
          ],
          see_also: ["member", "agent_key", "role"]
        ),
      agent_key:
        many(
          "The agents (API keys and OAuth connections) of the network, for its admin.",
          "action",
          [
            act(
              "list",
              "Live agents, newest first: id, kind, owner, name, profile, prefix, creation, expiry and last use; never a secret.",
              ["action"],
              ~w(actorId cursor limit),
              %{"action" => "list"}
            ),
            act(
              "revoke",
              "Revoke one agent: it does not get in again.",
              ~w(action id kind confirm),
              ~w(reason),
              %{"action" => "revoke", "id" => "<id>", "kind" => "key", "confirm" => "<id>"}
            )
          ],
          rules: [
            "Both need a key that may manage members (networks.member.manage) and an admin of the network.",
            "Only the agents of this network are listed or found; any other id answers not_found.",
            "Revoking a connection closes that client for that person in this network.",
            "No action creates a key: each person creates their own."
          ],
          see_also: ["member"]
        )
    }
  end

  defp invitation(action, does),
    do:
      act(action, does, ~w(action invitationId), [], %{
        "action" => action,
        "invitationId" => "invitation_<id>"
      })
end
