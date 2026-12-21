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

  @policy_keys ~w(level ttl requiredFields officialSource forbiddenData retention delegations defaultVisibility escalationDeadline custody)

  defp policy do
    %{
      type: "object",
      additionalProperties: false,
      properties: %{
        level: enum(~w(open reviewed protected)),
        ttl: %{
          oneOf: [
            str(),
            %{type: "object", additionalProperties: %{type: "string", minLength: 1}}
          ]
        },
        requiredFields: list(str(), 50),
        officialSource: bool(),
        forbiddenData: list(%{type: "string", maxLength: 200}, 50),
        retention: list(%{type: "object"}, 50),
        delegations: list(%{type: "object"}, 50),
        defaultVisibility: visibility(),
        escalationDeadline: str(),
        custody: %{
          type: "object",
          description:
            "What custody keeps here: fileTypes (extensions or media types) and maxBytes."
        }
      },
      description:
        "The write policy of the area, as in network.json. On update it is merged over the current one: " <>
          "send only what changes, and null to remove a key. Keys: #{Enum.join(@policy_keys, ", ")}."
    }
  end

  def manage_areas do
    obj(
      %{
        action: enum(~w(list create update retire)),
        areaId: id(),
        id: id(),
        parent: id(),
        owner: str(),
        steward: str(),
        description: %{
          type: "string",
          maxLength: 1000,
          description:
            "What the area is for and what to store in it. An empty text on update removes it."
        },
        visibility:
          Map.put(
            enum(~w(invisible discoverable open)),
            :description,
            "update: what the area shows to whoever has no permission on it: invisible (it does not exist for them), discoverable (they are told it exists, who owns it and that there is knowledge about their question, never its content) or open (they read it). Only the owner of the area or an admin of the network may set it, and it travels alone in the call."
          ),
        policy: policy(),
        version: int(0, 1_000_000_000),
        reason:
          Map.put(
            text(500),
            :description,
            "update with visibility: why the level changes; it stays in the history."
          ),
        confirm: str()
      },
      ["action"]
    )
  end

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

  def role do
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

  @doc "One tool, one intention: the workflow template of an area (ADR-080). `action` says which."
  def workflow do
    obj(
      %{
        action:
          enum(
            ~w(create get list update archive case-start case-get case-search status case-attach case-resume
               case-cancel diagram case-diagram)
          ),
        requestId: request_id(),
        id:
          Map.put(
            id(),
            :description,
            "get, update, archive, diagram: the workflow, workflow_<id>."
          ),
        area:
          Map.put(
            id(),
            :description,
            "create: the area of the workflow. get, case-start, diagram: instead of id. list, case-search, status: only this area."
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
        reason: Map.put(text(1000), :description, "archive, case-cancel: why."),
        target:
          obj(%{type: enum(~w(claim document pointer)), id: id()}, ["type", "id"])
          |> Map.put(:description, "case-attach: what to hang from the case."),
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

  defp workflow_phase do
    obj(%{
      name: Map.put(text(100), :description, "Unique in the workflow: others point at it."),
      responsible:
        obj(%{person: id(), agentOf: id(), role: id()})
        |> Map.put(
          :description,
          "Exactly one: person (actor id), agentOf (an agent of that person) or role (role:<slug>)."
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

  # The schema a tool validates its input with (ADR-049): the same map the Router advertises, so the
  # error a model reads and the contract it was given cannot drift apart.
  @builders %{
    manage_areas: :manage_areas,
    workflow: :workflow,
    member: :member,
    agent_key: :agent_key,
    admin_log: :admin_log,
    role: :role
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
