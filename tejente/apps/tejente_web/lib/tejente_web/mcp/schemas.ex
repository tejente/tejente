defmodule TejenteWeb.Mcp.Schemas do
  @moduledoc """
  JSON Schemas of the tools (`tools/0` names them): closed objects
  (no actor, no state, no unknown field, MC2), mandatory `requestId` on writes.
  A tool with a module in `Definitions` (ADR-096) has its schema there; the others are written here.
  """

  import TejenteWeb.Mcp.Definitions.Fields
  alias TejenteWeb.Mcp.Definitions

  # Network administration (ADR-035): the `networks` use cases behind the admin screens, so a key of a
  # network admin can configure the network from MCP. The membership `admin` flag decides on every call.

  def member do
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

  def admin_log do
    obj(
      %{
        action: enum(~w(list)),
        actorId: Map.put(id(), :description, "Only what this member did or had done to them."),
        event:
          enum(~w(invitation.sent invitation.resent invitation.revoked member.added member.updated
                  member.removed settings.changed password.reset role.assigned role.unassigned
                  role.expired agent.revoked)),
        from: %{type: "string", format: "date-time", description: "Entries at or after it."},
        until: %{type: "string", format: "date-time", description: "Entries at or before it."},
        cursor: Map.put(id(), :description, "The nextCursor of the previous page."),
        limit: int(1, 100, %{description: "Default 20."})
      },
      ["action"]
    )
  end

  def agent_key do
    obj(
      %{
        action: enum(~w(list revoke)),
        actorId: Map.put(id(), :description, "list: only the agents of this member."),
        cursor: Map.put(id(), :description, "list: the nextCursor of the previous page."),
        limit: int(1, 100, %{description: "list: default 20."}),
        id: Map.put(id(), :description, "revoke: the id of the agent, from list."),
        kind:
          Map.put(
            enum(~w(key connection)),
            :description,
            "revoke: the kind of the agent, from list."
          ),
        confirm: Map.put(str(), :description, "revoke: the same id again."),
        reason:
          Map.put(
            text(500),
            :description,
            "revoke: why, kept in the admin log."
          )
      },
      ["action"]
    )
  end

  # The schema a tool validates its input with (ADR-049): the same map the Router advertises, so the
  # error a model reads and the contract it was given cannot drift apart.
  @builders %{
    member: :member,
    agent_key: :agent_key,
    admin_log: :admin_log
  }

  @doc "The names of every tool with an input schema."
  def tools, do: Map.keys(Definitions.modules()) ++ Map.keys(@builders)

  @doc "The input schema of `tool`, as advertised to the client."
  @spec input(atom()) :: map()
  def input(tool) do
    case Definitions.modules() do
      %{^tool => definition} -> definition.schema()
      _ -> apply(__MODULE__, Map.fetch!(@builders, tool), [])
    end
  end
end
