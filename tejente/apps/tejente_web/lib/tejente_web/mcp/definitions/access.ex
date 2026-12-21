defmodule TejenteWeb.Mcp.Definitions.Access do
  @moduledoc """
  The `access` tool: what a client is told about it (ADR-096).

  One tool, one intention: asking for access to a door area (ADR-069). `action` says which.
  """
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        action: enum(~w(request list get cancel revoke)),
        requestId: request_id(),
        area:
          str(%{
            description:
              "request: the area you see as a door (the doors of a search or list_areas). list: only this area."
          }),
        reason:
          text(1000)
          |> Map.put(
            :description,
            "request: what you need the access for. revoke: why it is taken back. Never secrets or personal data."
          ),
        level:
          enum(~w(read propose))
          |> Map.put(:description, "request: read (default) or propose."),
        until:
          date()
          |> Map.put(
            :description,
            "request: optional end you ask for, ISO 8601, in the future. The owner may set another."
          ),
        id: id(),
        state: enum(~w(pending approved rejected cancelled expired)),
        limit: int(1, 100, %{description: "list: default 20."}),
        cursor: str(%{maxLength: 500})
      },
      ["action"]
    )
  end

  def description do
    "Ask for access to an area you only see as a door, and follow what you asked. Actions: request " <>
      "(requestId, area, reason: what for; level read or propose, until optional) asks its owner; list " <>
      "(state, area; what you asked and were given, and for who decides in an area, what was asked of it); get " <>
      "(id areq_…: the request, its grant and its history: who asked, who decided, what for, until when and " <>
      "when it expired or was revoked); cancel (requestId, id: only while pending); revoke (requestId, id, " <>
      "reason: only who decides in the area takes a grant back). The owner approves or rejects with decide, " <>
      "giving the areq_ id (approve takes validUntil, so access can be temporary), and the answer reaches you " <>
      "as a handoff. An area you cannot see does not exist: not_found. An agent asks for its person and uses " <>
      "the access inside what its key allows. Every call needs action; request, cancel and revoke need " <>
      "requestId (a new UUID). Never put secrets in a reason."
  end

  def help do
    many(
      "Access to a door area: ask its owner with a reason, follow it, and take back what was given.",
      "action",
      [
        act(
          "request",
          "Ask for access to an area you only see as a door (the doors of search or list_areas).",
          ~w(action requestId area reason),
          ~w(level until),
          %{
            "action" => "request",
            "requestId" => rid(),
            "area" => "sales",
            "reason" => "To prepare the offer for a wholesale client."
          }
        ),
        act(
          "list",
          "What you asked and were given; for who decides in an area, what was asked of it.",
          ["action"],
          ~w(area state limit cursor),
          %{"action" => "list", "state" => "pending"}
        ),
        act(
          "get",
          "One request with its grant and its history.",
          ~w(action id),
          [],
          %{"action" => "get", "id" => "areq_<id>"}
        ),
        act(
          "cancel",
          "Take back a request still pending.",
          ~w(action requestId id),
          [],
          %{"action" => "cancel", "requestId" => rid(), "id" => "areq_<id>"}
        ),
        act(
          "revoke",
          "Who decides in the area takes a grant in force back.",
          ~w(action requestId id reason),
          [],
          %{
            "action" => "revoke",
            "requestId" => rid(),
            "id" => "areq_<id>",
            "reason" => "The project ended."
          }
        )
      ],
      rules: [
        "Only a door can be asked for: an area you cannot see answers not_found, one you already read has nothing to ask.",
        "One open request per person and area.",
        "The owner decides with decide, ids [\"areq_<id>\"]; you are told by handoff. An agent cannot decide what it asked.",
        "A grant covers the area and its sub-areas that are not closed by a narrower audience or their own visibility; a claim restricted to a role still asks for that role. An agent never goes above its key.",
        "Access ends by itself at its until, with nothing to do."
      ],
      errors: [{"Approving with access", "The owner uses decide with ids [\"areq_<id>\"]."}],
      see_also: ["search", "decide", "explore"]
    )
  end
end
