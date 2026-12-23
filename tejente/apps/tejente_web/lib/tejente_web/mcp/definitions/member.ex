defmodule TejenteWeb.Mcp.Definitions.Member do
  @moduledoc "The `member` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        action:
          enum(
            ~w(list get invite create update reset_password remove resend_invitation revoke_invitation settings)
          ),
        actorId: id(),
        email: %{type: "string", format: "email", minLength: 1, maxLength: 200},
        kind: enum(~w(person agent)),
        roles: list(str(), 20),
        admin: bool(),
        invitationId: id(),
        confirm: str(),
        reason:
          Map.put(
            text(500),
            :description,
            "update and remove: why, up to 500 characters, kept in the admin log. Required to add role:admin."
          ),
        name: %{
          type: "string",
          maxLength: 60,
          description: "update: how the member is called in this network; empty removes it."
        },
        showMemberEmails: bool(),
        emailDocumentNotices: bool(),
        requestId: Map.put(request_id(), :description, "create: required."),
        revokeAgents:
          Map.put(
            bool(),
            :description,
            "reset_password: also revoke the person's keys and connections. Default false."
          )
      },
      ["action"]
    )
  end

  def description do
    "The people and agents of this network. Actions: list and get (actorId), the directory any member " <>
      "reads: name, actorId, kind, roles, agents (the ones that can receive a handoff; agentRefs adds their ids) and the e-mail " <>
      "only if the network shows them. For an admin of the network, with a key that may manage " <>
      "members, they also give e-mails, the admin flag and when each joined; list adds the " <>
      "invitations, the settings, the catalog of roles and the role assignment history (who granted, " <>
      "revoked or saw a role expire, when, why and until when), and get when each role ends. Admin only: " <>
      "invite (email, actorId; the link is returned once and sent by e-mail when configured), create " <>
      "(email, actorId, requestId; an account without e-mail: the temporary password is returned once and " <>
      "must be changed at sign-in; an e-mail that already has an account only joins), reset_password " <>
      "(actorId; confirm = actorId, revokeAgents: a new temporary password, returned once, that closes " <>
      "their sessions; refused for your own account, for an account with a role on the instance and for " <>
      "a person who is also in another network), update " <>
      "(actorId; kind, roles, admin, name; reason is required to add role:admin), remove (actorId; " <>
      "confirm = actorId; also revokes their keys and connections in this network), resend_invitation and revoke_invitation (invitationId) and settings " <>
      "(showMemberEmails, emailDocumentNotices). To add or take away single roles use role assign and " <>
      "unassign. The network always keeps one admin. Every call needs action."
  end

  def help do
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
          ["reason"],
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
        "create refuses an account that cannot be a member of this network (account_not_eligible): use another e-mail.",
        "reset_password is refused for your own account (own_account) and for one with a role on the instance (instance_account).",
        "A network admin cannot reset the password of a person who is also in another network (user_in_other_networks).",
        "Only roles of the catalog can be given to people and invitations: list shows the catalog; role create adds one first.",
        "To add or take away single roles use role assign and unassign.",
        "The network never loses its last admin (last_admin)."
      ],
      see_also: ["role", "manage_areas", "agent_key", "admin_log"]
    )
  end

  defp invitation(action, does),
    do:
      act(action, does, ~w(action invitationId), [], %{
        "action" => action,
        "invitationId" => "invitation_<id>"
      })
end
