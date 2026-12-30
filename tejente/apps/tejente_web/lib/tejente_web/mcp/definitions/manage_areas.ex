defmodule TejenteWeb.Mcp.Definitions.ManageAreas do
  @moduledoc "The `manage_areas` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  @policy_keys ~w(level ttl requiredFields officialSource forbiddenData retention delegations defaultVisibility escalationDeadline custody)

  def schema do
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

  def description do
    "Configure the areas of this network, as its admin (create, update, retire). action=list gives the tree, its status, the settings version and the roles (who owns, " <>
      "stewards or is delegated what, and how many members hold each: 0 holders means nobody " <>
      "decides). update merges the policy you send over the current one. The area goes in areaId or id. retire needs confirm = area id and only works on an empty area: claims in any state, open gaps and disputes, running imports, documents in custody and form submissions that still hold their data block it (who decides there removes those with form submission-delete). " <>
      "update also takes `visibility` (invisible, discoverable or open): what the area shows to whoever has no permission on it. Only the owner of the area (a person holding its owner role) or an admin of the network may set it, it travels alone in the call, a sub-area is never more open than its parent, and the change stays in the history (reason says why)."
  end

  def help do
    many(
      "Configure the areas, as a network admin.",
      "action",
      [
        act("list", "The area tree and the roles.", ["action"], [], %{"action" => "list"}),
        act(
          "create",
          "Create an area.",
          ~w(action id owner),
          ~w(areaId parent steward description policy version),
          %{"action" => "create", "id" => "finance", "owner" => "role:manager"}
        ),
        act(
          "update",
          "Change an area. With visibility, set what it shows to whoever has no permission on it: only the owner of the area (a person holding its owner role) or an admin of the network, and it travels alone in the call.",
          ~w(action areaId),
          ~w(id owner steward description policy version visibility reason),
          %{"action" => "update", "areaId" => "finance", "description" => "Invoices."}
        ),
        act("retire", "Ask to retire an area.", ~w(action areaId confirm), ["id"], %{
          "action" => "retire",
          "areaId" => "finance",
          "confirm" => "finance"
        })
      ],
      rules: [
        "create, update and retire take the area as id or areaId; two that differ are refused.",
        "confirm repeats the id of what you retire: it cannot be undone.",
        "visibility is invisible, discoverable or open: invisible means the area does not exist for who has no permission, discoverable means they are told it exists, who owns it and that there is knowledge about their question (never its content), open means they read it. A sub-area is never more open than its parent, and the change stays in the history (reason says why)."
      ]
    )
  end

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
end
