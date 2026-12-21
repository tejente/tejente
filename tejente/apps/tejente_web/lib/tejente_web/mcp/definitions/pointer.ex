defmodule TejenteWeb.Mcp.Definitions.Pointer do
  @moduledoc """
  The `pointer` tool: what a client is told about it (ADR-096).

  One tool, one intention: the pointers of an area (ADR-061). `action` says which.
  """
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    clearable = fn max, description ->
      %{type: "string", maxLength: max, description: description}
    end

    obj(
      %{
        action: enum(~w(create get search update revise link unlink retire verify)),
        outcome:
          enum(~w(ok broken))
          |> Map.put(
            :description,
            "verify: ok when you checked that the pointer resolves, broken when it does not (with reason)."
          ),
        requestId: request_id(),
        id: id(),
        target:
          str(%{
            description: "link, unlink: the claim (claim_…) or entity (entity_…) that uses it."
          }),
        useNote:
          text(1000)
          |> Map.put(
            :description,
            "link: how that claim or entity uses the pointer, the concrete criterion (never the live value nor secrets)."
          ),
        reason:
          text(1000)
          |> Map.put(
            :description,
            "retire: why (it cannot be undone). verify with outcome broken: what fails."
          ),
        area: id(),
        areas: ids(),
        name: text(200),
        description: text(1000),
        destination:
          str(%{
            description:
              "create: the entity the pointer points at, entity_<id> (entity search gives it). Its type says which instructions are needed."
          }),
        mcp:
          obj(%{name: text(200), source: %{type: "string", maxLength: 500}})
          |> Map.put(
            :description,
            "create, revise: the MCP the agent uses: name, and source (where to get it). A system needs it. An empty object clears it."
          ),
        locator: clearable.(500, "create, revise: a URL or a path. Empty clears it."),
        tool:
          clearable.(
            200,
            "create, revise: the tool of the MCP the agent calls. A system needs it. Empty clears it."
          ),
        params: %{
          type: "object",
          additionalProperties: %{type: "string", maxLength: 500},
          description:
            "create, revise: text to text, at most 20 entries, e.g. {\"customer\": \"{externalId}\"}. Never secrets. {} clears it."
        },
        skill:
          obj(%{area: id(), name: str(), channel: enum(~w(stable beta))})
          |> Map.put(
            :description,
            "create, revise: a skill of the library the agent installs: area, name, channel (stable by default). It must exist, be visible to you and not be archived. An empty object clears it."
          ),
        procedure:
          clearable.(
            4000,
            "create, revise: the steps in text. A generic entity needs it; an external person or document needs it or a skill. Never secrets. Empty clears it."
          ),
        accessNote:
          clearable.(
            1000,
            "create, revise: which account gets in and who may, in words. Never secrets. Empty clears it."
          ),
        contact:
          clearable.(
            200,
            "create, revise: the e-mail or channel of an external person. It is personal data. An external person needs it. Empty clears it."
          ),
        state: enum(~w(proposed active retired rejected)),
        text: %{type: "string", maxLength: 200},
        limit: int(1, 100, %{description: "Default 20."}),
        cursor: str(%{maxLength: 200})
      },
      ["action"]
    )
  end

  def description do
    "Pointers: where the live data of a thing is and how an agent gets there. Tejente is the map, not the " <>
      "system: it keeps no credentials and connects to nothing, so a pointer is an arrow to an entity (the " <>
      "destination) with a description of what lives there and the instructions an agent follows. Actions: " <>
      "create (requestId, area, name, description, destination: an entity you see; and the instructions its " <>
      "kind needs: a system needs mcp {name, source} and tool; an external person contact and skill or procedure; " <>
      "an external document skill or procedure; a generic entity procedure; a member or a custody document " <>
      "nothing; also locator, params, accessNote) proposes it: it does not exist for anybody but you and the " <>
      "owner of the area until the owner approves it with decide, giving its pointer_ id; get (id: the pointer " <>
      "with the instructions that rule, and the change that waits only if you wrote it or can approve), search " <>
      "(area/areas, state, name, text; pages of 20, up to 100 with limit, with total and nextCursor), update (requestId, id, " <>
      "name and description: direct, no approval) and revise (requestId, id and only the instructions that change: " <>
      "a new revision, pending until the owner approves it with decide, giving its ptrr_ id; the last approved " <>
      "one rules meanwhile and only one waits at a time). A pointer you cannot see, or whose destination you cannot " <>
      "see, does not exist for you. Never put secrets or credentials in a pointer: say with which account one gets " <>
      "in (accessNote), never the password. The contact is personal data. Every call needs action; create, " <>
      "update, revise, link, unlink, retire and verify need requestId (a new UUID). Only the owner of the area " <>
      "(or a delegate) links, unlinks and retires: link (id, target: a claim or entity you see, useNote) hangs " <>
      "it on the pointer so that answers carry it, or changes its note; unlink (id, target) takes it off; " <>
      "retire (id, reason) removes it from every answer with its links and cannot be undone. verify (id, " <>
      "outcome ok or broken, reason when broken), for whoever writes in the area, records whether the pointer " <>
      "still resolves: never use a broken one nor invent its value."
  end

  def help do
    many(
      "Pointers: where the live data of a thing is and how an agent gets there. An arrow to an entity, with what lives there and the instructions to follow.",
      "action",
      [
        act(
          "create",
          "Propose a pointer to an entity you see. It is proposed: only you and the owner of the area know it until the owner approves it with decide (id pointer_…).",
          ~w(action requestId area name description destination),
          ~w(mcp locator tool params skill procedure accessNote contact),
          %{
            "action" => "create",
            "requestId" => rid(),
            "area" => "general",
            "name" => "ERP clients",
            "description" => "Billing data of the clients: who pays, how much, since when.",
            "destination" => "entity_<id>",
            "mcp" => %{"name" => "erp-mcp", "source" => "the internal catalog"},
            "tool" => "get_client"
          }
        ),
        act(
          "get",
          "One pointer with the instructions that rule. The change that waits is shown only to who wrote it and to who can approve.",
          ~w(action id),
          [],
          %{"action" => "get", "id" => "pointer_<id>"}
        ),
        act(
          "search",
          "Find the pointers you know of, by name, words of the description, area or state, 20 per page, up to 100 with limit.",
          ["action"],
          ~w(area areas state name text limit cursor),
          %{"action" => "search", "text" => "billing"}
        ),
        act(
          "update",
          "Change the name or the description, directly and without approval. The instructions are changed with revise.",
          ~w(action requestId id),
          ~w(name description),
          %{
            "action" => "update",
            "requestId" => rid(),
            "id" => "pointer_<id>",
            "description" => "Billing and credit data of the clients."
          }
        ),
        act(
          "revise",
          "Propose new instructions: send only what changes. It is a pending revision (ptrr_…) the owner approves with decide; the last approved one rules meanwhile, and only one waits at a time.",
          ~w(action requestId id),
          ~w(mcp locator tool params skill procedure accessNote contact),
          %{
            "action" => "revise",
            "requestId" => rid(),
            "id" => "pointer_<id>",
            "tool" => "get_customer"
          }
        )
      ] ++ pointer_link_actions(),
      rules: [
        "A claim of type pointer is no longer proposed: create a pointer and link it to the claim.",
        "Linking, changing a useNote and unlinking are for the owner of the area of the pointer (or a delegate), as retiring is: who writes there and is not the owner is refused.",
        "What a claim or entity uses is a link with its own useNote; the pointer is shared. search and get_claim add the active pointers you see (at most 5) in pointers, each with its instruction: follow it, never answer with the claim as the value.",
        "What the destination needs: a system needs mcp and tool; an external person needs contact and skill or procedure; an external document needs skill or procedure; a generic entity needs procedure; a member (reach them with a handoff) or a custody document (read it with custody get) needs nothing.",
        "Never put secrets or credentials in a pointer: params, procedure and accessNote go through the forbidden data of the area. Say with which account one gets in and who may, in accessNote; never the password. The contact of an external person is personal data.",
        "A skill is a reference to the library: {area, name, channel}; it must exist, be visible to you and not be archived when you write it.",
        "The owner decides a pointer with decide, ids [\"pointer_<id>\"], and a change of instructions with ids [\"ptrr_<id>\"], one by one, approve or reject with a reason. The first instructions are decided with their pointer.",
        "revise replaces field by field what rules now; an empty text, {} or an empty object clears a field, and the result must still have what the destination needs. A second revise while one waits is refused naming it.",
        "Health: status broken means do not use it, never invent the value and tell its owner; status stale (not verified for over a year, or the days of the network) means check it before relying on it and verify it.",
        "The owner of the area is told by handoff once when a pointer breaks or goes stale; unanswered for 3 days (or the days of the network), a gap is opened in the area.",
        "A pointer is invisible, the same as a missing one, to whoever does not see its area or its destination entity."
      ],
      errors: [
        {"Sending pointerId", "id names the pointer."},
        {"Sending entity or entityId", "The entity it points at is destination."},
        {"Changing instructions with update", "update changes name and description; use revise."},
        {"Approving with pointer",
         "The owner uses decide with ids [\"pointer_<id>\"] or [\"ptrr_<id>\"]."}
      ],
      see_also: ["decide", "entity", "skill", "explore"]
    )
  end

  defp pointer_link_actions do
    [
      act(
        "link",
        "Only the owner of the area (or a delegate): hang a claim or an entity on an active pointer, with how it uses it. Linking again changes the note.",
        ~w(action requestId id target useNote),
        [],
        %{
          "action" => "link",
          "requestId" => rid(),
          "id" => "pointer_<id>",
          "target" => "claim_<id>",
          "useNote" => "Divide the square metres by the beds and leave out those before 2020."
        }
      ),
      act(
        "unlink",
        "Only the owner of the area (or a delegate): take a claim or an entity off a pointer.",
        ~w(action requestId id target),
        [],
        %{
          "action" => "unlink",
          "requestId" => rid(),
          "id" => "pointer_<id>",
          "target" => "claim_<id>"
        }
      ),
      act(
        "retire",
        "The owner of the area retires an active pointer: it leaves every answer and its links are removed. It cannot be undone; to bring it back, propose a new one.",
        ~w(action requestId id reason),
        [],
        %{
          "action" => "retire",
          "requestId" => rid(),
          "id" => "pointer_<id>",
          "reason" => "The ERP was replaced."
        }
      ),
      act(
        "verify",
        "For whoever writes in the area: record that you checked the pointer (outcome ok) or that it does not resolve (broken, with reason). Broken tells the owner; ok closes the gap it had opened.",
        ~w(action requestId id outcome),
        ~w(reason),
        %{
          "action" => "verify",
          "requestId" => rid(),
          "id" => "pointer_<id>",
          "outcome" => "broken",
          "reason" => "The tool get_client no longer exists in that MCP."
        }
      )
    ]
  end
end
