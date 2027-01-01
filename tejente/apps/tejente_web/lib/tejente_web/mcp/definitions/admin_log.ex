defmodule TejenteWeb.Mcp.Definitions.AdminLog do
  @moduledoc "The `admin_log` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        action: enum(~w(list)),
        actorId: Map.put(id(), :description, "Only what this member did or had done to them."),
        event:
          enum(~w(invitation.sent invitation.resent invitation.revoked member.added member.updated
                  member.removed member.awaiting_changed member.awaiting_discarded settings.changed password.reset role.assigned role.unassigned
                  role.expired agent.revoked export.requested export.downloaded
                  export.removed)),
        from: %{type: "string", format: "date-time", description: "Entries at or after it."},
        until: %{type: "string", format: "date-time", description: "Entries at or before it."},
        cursor: Map.put(id(), :description, "The nextCursor of the previous page."),
        limit: int(1, 100, %{description: "Default 20."})
      },
      ["action"]
    )
  end

  def description do
    "What was done to the people of this network, over MCP or the web, for its admin, with a key that " <>
      "may manage members. Action list (actorId: who did it or on whom; event; from, until; cursor; " <>
      "limit, up to 100): at, by, event, on, reason and detail, newest first, with total. It holds ids only, never a password, " <>
      "a key or a token, and nothing can edit or delete it. A password reset or a revoked agent shows " <>
      "a moment after it happens. Every call needs action."
  end

  def help do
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
        "Invitations, accounts, changes, removals (also of those who wait since an import), settings, password resets, role assignments, expiries, revoked agents and whole exports of the network (asked for, downloaded, removed) are recorded, from MCP and from the web.",
        "Refused calls and repeats that change nothing add no entry; reads are not recorded.",
        "Entries cannot be edited or deleted, and what happened before the log existed is not in it."
      ],
      see_also: ["member", "agent_key", "role"]
    )
  end
end
