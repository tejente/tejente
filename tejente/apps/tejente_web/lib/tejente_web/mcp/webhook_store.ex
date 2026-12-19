defmodule TejenteWeb.Mcp.WebhookStore do
  @moduledoc """
  Where the webhook subscriptions of MCP events live (MC7): in the database, per network, with the
  secret encrypted (`Tejente.Knowledge.Infrastructure.EventSubscriptions`), so a restart or a deploy keeps
  them and the server may grant ones that never expire. What a subscription keeps of its session
  (`assigns`: network, member and deps) is rebuilt from the network's current configuration, so a
  member removed since, or a network deleted, ends the subscription.
  """
  @behaviour Phantom.Event.Webhook.Store

  alias Phantom.Event.Webhook
  alias Tejente.Knowledge.Infrastructure.EventSubscriptions
  alias TejenteWeb.Composition

  @impl true
  def durable?, do: true

  @impl true
  def put(_router, %Webhook{assigns: %{network: network, member: member}} = s) do
    EventSubscriptions.put(%{
      network_id: network,
      id: s.id,
      name: s.name,
      arguments: s.arguments,
      url: s.url,
      secret: s.secret,
      principal: s.principal,
      member_id: member.id,
      cursor: s.cursor,
      refresh_before: s.refresh_before
    })
  end

  @impl true
  def delete(_router, id), do: EventSubscriptions.delete(id)

  @impl true
  def fetch(router, id) do
    with {:ok, row} <- EventSubscriptions.fetch(id),
         %Webhook{} = webhook <- rebuild(router, row) do
      {:ok, webhook}
    else
      _ -> :error
    end
  end

  @impl true
  def list(router),
    do: EventSubscriptions.list() |> Enum.map(&rebuild(router, &1)) |> Enum.reject(&is_nil/1)

  defp rebuild(router, row) do
    with {:ok, config, :active} <- Composition.load_config(row.network_id),
         %{} = member <- config.actors[row.member_id] do
      %Webhook{
        id: row.id,
        router: router,
        name: row.name,
        arguments: row.arguments,
        url: row.url,
        secret: row.secret,
        principal: row.principal,
        cursor: row.cursor,
        refresh_before: row.refresh_before,
        assigns: %{
          network: row.network_id,
          network_status: :active,
          member: member,
          deps: Composition.deps(row.network_id, config)
        }
      }
    else
      _ -> nil
    end
  end
end
