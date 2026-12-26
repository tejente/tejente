defmodule TejenteWeb.Mcp.Definitions.Subscribe do
  @moduledoc "The `subscribe` tool: what a client is told about it (ADR-096)."
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        requestId: request_id(),
        target: target(),
        events: list(enum(~w(change expiry dispute suspicion)), 4),
        until: date(),
        cancel: id()
      },
      ["requestId"]
    )
  end

  def description do
    "Be notified when a claim, an area or a question changes. Give `target`, " <>
      "{\"claim\": \"claim_…\"} or {\"area\": \"general\"}, or `cancel` with a subscription id."
  end

  def help do
    one(
      schema(),
      "Follow a claim, an area or a query, or stop following.",
      ["requestId"],
      [
        %{"requestId" => rid(), "target" => %{"area" => "general"}},
        %{"requestId" => rid(), "cancel" => "subscription_<id>"}
      ],
      rules: [
        "Send target to follow or cancel to stop.",
        "This one follows knowledge. To be told by e-mail what happens to a workflow and its cases, use " <>
          "workflow subscribe."
      ],
      see_also: ["list_subscriptions", "workflow"]
    )
  end

  defp target do
    %{
      oneOf: [
        obj(%{claim: id()}, ["claim"]),
        obj(%{area: id(), tag: str(%{maxLength: 50})}, ["area"]),
        obj(%{query: text(2000), areas: ids()}, ["query"])
      ]
    }
  end
end
