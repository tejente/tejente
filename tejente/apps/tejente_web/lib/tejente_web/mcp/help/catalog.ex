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
