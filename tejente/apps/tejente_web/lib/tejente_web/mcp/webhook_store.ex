defmodule TejenteWeb.Mcp.WebhookStore do
  @moduledoc """
  Where the webhook subscriptions of MCP events live (MC7): in the database, per network, with the
  secret encrypted (`Tejente.Knowledge.Infrastructure.EventSubscriptions`), so a restart or a deploy keeps
  them and the server may grant ones that never expire. What a subscription keeps of its session
  (`assigns`: network, member and deps) is rebuilt from the network's current configuration, so a
  member removed since, or a network deleted, ends the subscription. The row also keeps the ids of the key or
  OAuth connection that subscribed last (MC36, ADR-124), which the delivery reads before each read.

  With several servers (MC26-MC29, ADR-112) a row is delivered by one of them. What a delivery reads of its
  subscription carries the lease it holds it with (`assigns.lease`), so its writes change nothing once the
  row is another's; only a write without it (`events/subscribe`) inserts. No callback raises inside a
  delivery process: restarts of one would end the deliveries of all.
  """
  @behaviour Phantom.Event.Webhook.Store

  alias Phantom.Event.Webhook
  alias Tejente.Knowledge.Infrastructure.EventSubscriptions
  alias Tejente.Shared.Actor
  alias TejenteWeb.Composition
  alias TejenteWeb.Mcp.Deliveries

  require Logger

  @impl true
  def durable?, do: true

  @impl true
  def put(_router, %Webhook{assigns: %{lease: lease}} = s),
    do: quietly(:ok, fn -> EventSubscriptions.save(row(s), lease) end)

  def put(_router, %Webhook{} = s),
    do: EventSubscriptions.put(row(s), Deliveries.owner(), Deliveries.setting(:lease_ms))

  @impl true
  def delete(_router, id) do
    # the delivery has removed the row with its key: one with this id by now is another subscription
    if Deliveries.ended?(id), do: :ok, else: remove(id)
  end

  defp remove(id) do
    case Deliveries.own_lease(id) do
      nil ->
        EventSubscriptions.delete(id)

      # a delivery ending its subscription (expired, refused): only while the row is its own
      lease ->
        quietly(:ok, fn -> EventSubscriptions.delete(lease.network, id, {:lease, lease}) end)
    end
  end

  # What a delivery starts with: nothing unless this server holds the row. A start of the coordinator has
  # read it already (`Deliveries.prepared/1`), so it does not wait for the database here, where the
  # supervisor of the library waits too.
  @impl true
  def fetch(router, id) do
    case Deliveries.prepared(id) do
      {subscription, epoch} ->
        # recorded before the epoch is looked at, so a stop of everything either finds it or is seen
        Deliveries.started(subscription.assigns.lease)
        if epoch == Deliveries.epoch(), do: {:ok, subscription}, else: :error

      nil ->
        read_now(router, id)
    end
  end

  defp read_now(router, id) do
    case prepare(router, id) do
      {:ok, subscription} ->
        Deliveries.started(subscription.assigns.lease)
        {:ok, subscription}

      _ ->
        :error
    end
  end

  @doc """
  The subscription `id` as its delivery takes it, with its lease: `:gone` when this server does not hold the
  row or the subscription has expired, `:error` when it cannot be read or its session cannot be rebuilt.
  """
  def prepare(router, id) do
    quietly(:error, fn ->
      with {:ok, row} <- EventSubscriptions.fetch(id),
           %{live: true, expired: false} = held <-
             EventSubscriptions.state(row.network_id, id, row.principal),
           true <- held.owner == Deliveries.owner() do
        leased(router, row, held)
      else
        _ -> :gone
      end
    end)
  end

  defp leased(router, row, held) do
    case rebuild(router, row) do
      %Webhook{} = webhook ->
        lease = %{
          id: row.id,
          network: row.network_id,
          owner: held.owner,
          generation: held.generation
        }

        {:ok, %{webhook | assigns: Map.put(webhook.assigns, :lease, lease)}}

      nil ->
        :error
    end
  end

  @doc "The ids of the key behind a request and of its user; `{nil, nil}` when it has no key."
  @spec key_of(map()) :: EventSubscriptions.key()
  def key_of(%{actor: %Actor{kind: :agent, id: id, on_behalf_of: user}}), do: {id, user}
  def key_of(_assigns), do: {nil, nil}

  # a delivery's session has no key: `save/2` leaves the stored one as it is
  defp row(%Webhook{assigns: %{network: network, member: member} = assigns} = s) do
    {key_id, user_id} = key_of(assigns)

    %{
      key_id: key_id,
      user_id: user_id,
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
    }
  end

  # Only the kind of failure is logged: a message could carry the parameters of the query.
  defp quietly(otherwise, fun) do
    fun.()
  rescue
    exception ->
      Logger.warning("MCP webhooks: the store failed (#{inspect(exception.__struct__)})")
      otherwise
  catch
    :exit, _ ->
      Logger.warning("MCP webhooks: the store failed (exit)")
      otherwise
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
