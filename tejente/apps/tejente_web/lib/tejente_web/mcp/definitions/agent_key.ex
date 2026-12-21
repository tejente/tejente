defmodule TejenteWeb.Mcp.Definitions.AgentKey do
  @moduledoc "The `agent_key` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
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

  def description do
    "The agents (API keys and OAuth connections) of this network, for its admin, with a key that may " <>
      "manage members. Actions: list (actorId, cursor, limit: id, kind, owner, name, profile, prefix, " <>
      "creation, expiry and last use; never a secret) and revoke (id, kind key or connection, confirm = " <>
      "id, optional reason: that agent does not get in again). There is no action to create a key: " <>
      "it is born in the hands of its person. Every call needs action."
  end

  def help do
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
  end
end
