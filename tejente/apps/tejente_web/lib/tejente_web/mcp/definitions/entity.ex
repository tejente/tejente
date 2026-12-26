defmodule TejenteWeb.Mcp.Definitions.Entity do
  @moduledoc """
  The `entity` tool: what a client is told about it (ADR-096).

  One tool, one intention: the light entities of an area (ADR-060). `action` says which; `types` takes `op`.
  """
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    clearable = fn description ->
      %{type: "string", maxLength: 200, description: description}
    end

    obj(
      %{
        action: enum(~w(search get create update link unlink merge delete types)),
        op: enum(~w(list declare retire)),
        requestId: request_id(),
        id: id(),
        area: id(),
        areas: ids(),
        type:
          str(%{
            description:
              "The name of a type the owner of the area declared (entity types, op list)."
          }),
        name: text(200),
        aliases: list(text(200), 10),
        externalId:
          clearable.(
            "The id of the entity in its own system; unique per area and type. Empty clears it."
          ),
        responsible: clearable.("A member, only as an exception. Empty clears it."),
        webhookUrl:
          clearable.(
            "system types: the address of the system. Needs knowledge.entity.trust: an agent cannot set or empty it, an administrator of the network does it on the web. For the same reason a type change or a merge that would lose the address is refused."
          ),
        trusted: %{
          type: "boolean",
          description:
            "system types: declared trusted. Needs knowledge.entity.trust: an agent cannot set it, an administrator of the network does it on the web."
        },
        personKind: enum(~w(member external)),
        memberId: id(),
        documentKind: enum(~w(custody external)),
        documentId: id(),
        kind: enum(~w(generic system person document)),
        description: %{type: "string", maxLength: 500},
        reason: %{
          type: "string",
          maxLength: 1000,
          description:
            "Why, up to 1000 characters. merge needs it (say why they are the same thing) and so does delete (say why it is deleted)."
        },
        target:
          str(%{
            description:
              "link, unlink: the id of the claim, work or gap that hangs on the entity (claim_…, work_…, gap_…)."
          }),
        from: str(%{description: "merge: the entity that is absorbed and stops existing."}),
        into: str(%{description: "merge: the entity that survives and keeps everything."}),
        dryRun: %{
          type: "boolean",
          description:
            "create: check everything and list similar entities without creating anything."
        },
        alias: str(%{description: "search: exact alias."}),
        text: %{type: "string", maxLength: 200},
        limit: int(1, 100, %{description: "Default 20."}),
        cursor: str(%{maxLength: 200})
      },
      ["action"]
    )
  end

  def description do
    "The light things knowledge hangs on: clients, projects, systems, people, documents. An entity is only " <>
      "what identifies the thing (name, aliases, an external id in its own system); never personal or " <>
      "changing data. It lives in one area (whoever cannot see the area does not see it) and has a type the " <>
      "owner of the area declared. Actions: search (filters area/areas, type, name, alias, externalId, " <>
      "text; pages of 20, up to 100 with limit, with total and nextCursor), get (with history and what hangs on it: active claims, " <>
      "open works and open gaps you see), create (area, type, name; " <>
      "aliases, externalId, responsible, and by the kind of the type webhookUrl and trusted, personKind and " <>
      "memberId, documentKind and documentId) without approval (it warns with similar entities and takes " <>
      "dryRun), update, link and unlink (hang a claim, work or gap on the entity: target), merge (from, into, " <>
      "reason: the owner of the area or an administrator; the absorbed id redirects to the survivor), delete (id, reason: the owner of the area or an administrator; it removes the entity, " <>
      "the claims that hang only on it and every text derived from them, and cannot be undone), and types (op list, declare, retire: " <>
      "declaring and retiring belong to the owner of the area; a type with entities is not retired). " <>
      "trusted and webhookUrl need the permission knowledge.entity.trust: an agent cannot set them, " <>
      "an administrator of the network does it on the web; changing the type or the address turns " <>
      "trusted off, and without that permission a type change or a merge that would lose the address is refused. Never put secrets or " <>
      "personal data in an entity. Every call needs action; create, update, link, unlink, merge, delete and types " <>
      "declare or retire need requestId (a new UUID)."
  end

  def help do
    many(
      "The light things knowledge hangs on: clients, projects, systems, people and documents, in an area.",
      "action",
      [
        act(
          "search",
          "Find entities by name, alias, external id or words, 20 per page, up to 100 with limit.",
          ["action"],
          ~w(area areas type name alias externalId text limit cursor),
          %{"action" => "search", "alias" => "Benimaclet"}
        ),
        act(
          "get",
          "One entity with its fields, its history and what hangs on it: up to 20 active claims, open works and open gaps you see, with totals. The id of a merged entity answers the one that survived. pointers lists the active pointers you see that the entity uses or is the destination of (where its live data is, never the data). A deleted entity answers gone with a record that has no data.",
          ~w(action id),
          [],
          %{
            "action" => "get",
            "id" => "entity_<id>"
          }
        ),
        act(
          "create",
          "Create an entity of a type of the area, with no approval.",
          ~w(action requestId area type name),
          ~w(aliases externalId responsible webhookUrl trusted personKind memberId documentKind documentId reason dryRun),
          %{
            "action" => "create",
            "requestId" => rid(),
            "area" => "general",
            "type" => "client",
            "name" => "Residencial Benimaclet",
            "aliases" => ["Benimaclet"],
            "externalId" => "CLI-0042"
          }
        ),
        act(
          "update",
          "Change the name, aliases, external id, type or the fields of its kind.",
          ~w(action requestId id),
          ~w(name aliases externalId responsible type webhookUrl trusted personKind memberId documentKind documentId reason),
          %{
            "action" => "update",
            "requestId" => rid(),
            "id" => "entity_<id>",
            "aliases" => ["Benimaclet", "Res. Benimaclet"],
            "reason" => "The CRM calls it that."
          }
        ),
        act(
          "link",
          "Hang a claim, a work or a gap you see on an entity, so its card shows it. The same link twice is one.",
          ~w(action requestId id target),
          [],
          %{
            "action" => "link",
            "requestId" => rid(),
            "id" => "entity_<id>",
            "target" => "claim_<id>"
          }
        ),
        act(
          "unlink",
          "Take a claim, a work or a gap off an entity.",
          ~w(action requestId id target),
          [],
          %{
            "action" => "unlink",
            "requestId" => rid(),
            "id" => "entity_<id>",
            "target" => "claim_<id>"
          }
        ),
        act(
          "merge",
          "Two entities that are the same thing become one: the survivor keeps both sets of aliases and links, the absorbed id redirects to it. Only the owner of the area or an administrator. It cannot be undone.",
          ~w(action requestId from into reason),
          [],
          %{
            "action" => "merge",
            "requestId" => rid(),
            "from" => "entity_<absorbed>",
            "into" => "entity_<survivor>",
            "reason" => "Same client, registered twice by two agents."
          }
        ),
        act(
          "delete",
          "Delete an entity for data protection, with the claims that hang only on it; nothing derived from its text stays, only a record with no data. Only the owner of the area or an administrator. It cannot be undone.",
          ~w(action requestId id reason),
          [],
          %{
            "action" => "delete",
            "requestId" => rid(),
            "id" => "entity_<id>",
            "reason" => "The data subject asked to be forgotten."
          }
        ),
        act(
          "types",
          "op list: the types of the areas you see. op declare or retire: only the owner of the area.",
          ~w(action op),
          ~w(requestId area name kind description),
          %{
            "action" => "types",
            "op" => "declare",
            "requestId" => rid(),
            "area" => "general",
            "name" => "client",
            "kind" => "generic",
            "description" => "Who pays for the work."
          }
        )
      ],
      rules: [
        "A type must be declared in the area before an entity of it is created: types list shows them, the owner of the area declares them.",
        "An entity is only what identifies the thing; never personal or changing data, never secrets: that lives in its own system.",
        "A person has no contact data. A system has webhookUrl and trusted, which need knowledge.entity.trust: an agent cannot set them, an administrator of the network does it on the web; changing the type or the address turns trusted off. Without that permission a type change or a merge that would lose the address is refused: an administrator settles the address on the web first.",
        "externalId is unique per area and type. An empty externalId or responsible clears it.",
        "aliases replaces the whole list; at most 10.",
        "create warns instead of refusing: similar lists up to 3 entities of the area and type with the same or a nearly identical name or alias, and the entity is created all the same. dryRun checks and lists them without creating; read similar first and use link, update or merge if it is the same thing.",
        "merge needs a reason, both entities in the same area and type, and no two different externalId. It keeps the aliases of both and the name of the absorbed one as an alias; there is no split.",
        "delete needs a reason, the owner of the area who sees every area of the claims that go (or an administrator), and removes the entity, the claims that hang only on it (whatever their area or state) and everything derived from them: events keep their place but lose their content, and so do the history, the indexes, the question and verdict caches, the uses and the pending notices; the questions asked about it and the gaps a search predicted with its name go too. Claims that hang on other entities are only unlinked, and works and gaps are unlinked and kept. The answer says what was deleted and what was unlinked; the entity then answers gone, with a record that has no data. Documents of custody are not touched. It cannot be undone.",
        "whoami and list_areas show, by area, the entity types and how many entities each has, only for the areas you see and if your key reads entities.",
        "A search that names an entity (by name, alias or externalId) answers entities apart from results, with a summary of what hangs on each: read the card with get. It is not an answer, and it never changes outcome.",
        "link with an external node such as project:benimaclet also hangs the claim on the entity whose type is project and whose externalId or alias is benimaclet, when there is exactly one; with several it says so and chooses none.",
        "types needs op (list, declare or retire); declare takes kind: generic, system, person or document."
      ],
      errors: [
        {"Sending entityId", "id names the entity."},
        {"Sending kind to create", "An entity has the kind of its type: say type."},
        {"Sending email or phone", "An entity keeps no contact data."}
      ],
      see_also: ["link", "search", "work", "list_areas"]
    )
  end
end
