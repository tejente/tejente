defmodule TejenteWeb.OutboxLive do
  @moduledoc """
  Per-outbox delivery stats, lag (BUS3) and dead letters (R6, R11): retry one,
  retry all of a subscriber, or discard one (BUS2). Below, the trays of `pending` by network
  (ADR-073), with their rebuild.
  With `hex_gen.exs auth`, it needs `ops.outbox.manage`.
  """
  use TejenteWeb, :live_view

  alias Tejente.EventBus.Admin
  alias TejenteWeb.{Cajetin, PendingTrays}

  @refresh_ms 2_000

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: :timer.send_interval(@refresh_ms, :refresh)
    # current_actor comes from the auth on_mount hook when the project has one
    {:ok,
     socket
     |> assign(page_title: "Outbox")
     |> assign_new(:current_actor, fn -> nil end)
     |> load()}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("retry", %{"outbox" => outbox, "id" => id}, socket) do
    socket =
      case with_outbox(outbox, &Admin.retry(&1, String.to_integer(id))) do
        :ok -> put_flash(socket, :info, gettext("Delivery %{id} scheduled for retry.", id: id))
        _ -> put_flash(socket, :error, gettext("You cannot find that delivery."))
      end

    {:noreply, load(socket)}
  end

  def handle_event("retry_all", %{"outbox" => outbox, "subscriber" => subscriber}, socket) do
    socket =
      case with_outbox(outbox, &Admin.retry_all(&1, subscriber)) do
        {:ok, n} ->
          put_flash(
            socket,
            :info,
            ngettext(
              "%{count} dead delivery of %{subscriber} scheduled.",
              "%{count} dead deliveries of %{subscriber} scheduled.",
              n,
              subscriber: subscriber
            )
          )

        _ ->
          put_flash(socket, :error, gettext("Unknown outbox."))
      end

    {:noreply, load(socket)}
  end

  def handle_event("discard", %{"outbox" => outbox, "id" => id}, socket) do
    socket =
      case with_outbox(outbox, &Admin.discard(&1, String.to_integer(id))) do
        :ok -> put_flash(socket, :info, gettext("Delivery %{id} discarded.", id: id))
        _ -> put_flash(socket, :error, gettext("You cannot find that delivery."))
      end

    {:noreply, load(socket)}
  end

  def handle_event("rebuild_pending", %{"network" => network}, socket) do
    socket =
      case PendingTrays.rebuild(network) do
        {:ok, %{trays: n}} ->
          put_flash(
            socket,
            :info,
            ngettext("%{count} tray rebuilt.", "%{count} trays rebuilt.", n)
          )

        _ ->
          put_flash(socket, :error, gettext("Unknown network."))
      end

    {:noreply, load(socket)}
  end

  # the outbox comes from the client: only configured ones are accepted
  defp with_outbox(name, fun) do
    case Enum.find(Admin.outboxes(), &(inspect(&1) == name)) do
      nil -> {:error, :unknown_outbox}
      outbox -> fun.(outbox)
    end
  end

  defp load(socket) do
    outboxes =
      for outbox <- Admin.outboxes() do
        lag = Map.new(Admin.lag(outbox), &{&1.subscriber, &1.oldest_pending_age_ms})

        stats =
          for s <- Admin.stats(outbox), do: Map.put(s, :oldest_pending_age_ms, lag[s.subscriber])

        %{name: inspect(outbox), stats: stats, dead: Admin.dead(outbox)}
      end

    assign(socket, outboxes: outboxes, trays: PendingTrays.overview())
  end

  defp age(nil), do: "—"
  defp age(ms) when ms < 1_000, do: "#{ms} ms"
  defp age(ms) when ms < 60_000, do: "#{div(ms, 1_000)} s"
  defp age(ms) when ms < 3_600_000, do: "#{div(ms, 60_000)} min"
  defp age(ms), do: "#{div(ms, 3_600_000)} h"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.instance flash={@flash} active={:outbox} width={:wide} {header_assigns(assigns)}>
      <Cajetin.page_header
        title="Outbox"
        intro={gettext("Event deliveries by subscriber, lag and dead deliveries.")}
      />

      <section :for={outbox <- @outboxes} class="cj-card">
        <h2 class="cj-pad font-bold" style="font-family: ui-monospace, monospace; font-size: 13px">
          {outbox.name}
        </h2>
        <div class="cj-scroll">
          <table class="cj-table">
            <thead>
              <tr>
                <th>{gettext("Subscriber")}</th>
                <th class="cj-num">{gettext("Pending")}</th>
                <th class="cj-num">{gettext("Oldest")}</th>
                <th class="cj-num">{gettext("Processing")}</th>
                <th class="cj-num">{gettext("Delivered")}</th>
                <th class="cj-num">{gettext("Dead")}</th>
                <th class="cj-num">{gettext("Discarded")}</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={s <- outbox.stats}>
                <td style="font-family: ui-monospace, monospace">{s.subscriber}</td>
                <td class="cj-num">{s.pending}</td>
                <td class="cj-num">{age(s.oldest_pending_age_ms)}</td>
                <td class="cj-num">{s.processing}</td>
                <td class="cj-num">{s.done}</td>
                <td
                  class="cj-num"
                  style={if s.dead > 0, do: "color: var(--cj-danger); font-weight: 700", else: nil}
                >
                  {s.dead}
                </td>
                <td class="cj-num">{s.discarded}</td>
                <td>
                  <Cajetin.button
                    :if={s.dead > 0}
                    id={"retry-all-#{s.subscriber}"}
                    phx-click="retry_all"
                    phx-value-outbox={outbox.name}
                    phx-value-subscriber={s.subscriber}
                    quiet
                  >
                    {gettext("Retry all")}
                  </Cajetin.button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div :if={outbox.dead != []} class="cj-pad" style="border-top: 1px solid var(--cj-ink)">
          <h3 class="font-bold">{gettext("Dead deliveries")}</h3>
          <ul class="cj-stack" style="margin-top: 12px">
            <li
              :for={d <- outbox.dead}
              id={"dead-#{d.id}"}
              class="cj-actions"
              style="align-items: flex-start"
            >
              <div style="flex: 1; min-width: 0">
                <div style="font-family: ui-monospace, monospace; font-size: 13px">
                  {d.subscriber} · {d.event} · {gettext("%{count} attempts", count: d.attempts)}
                </div>
                <p class="cj-hint" style="white-space: pre-wrap; overflow-wrap: anywhere">
                  {d.last_error}
                </p>
              </div>
              <Cajetin.button
                phx-click="retry"
                phx-value-outbox={outbox.name}
                phx-value-id={d.id}
                quiet
              >
                {gettext("Retry")}
              </Cajetin.button>
              <Cajetin.button
                phx-click="discard"
                phx-value-outbox={outbox.name}
                phx-value-id={d.id}
                data-confirm={gettext("Discard this delivery? It will not be retried.")}
                danger
              >
                {gettext("Discard")}
              </Cajetin.button>
            </li>
          </ul>
        </div>
      </section>

      <section :if={@trays != []} id="pending-trays" class="cj-card">
        <h2 class="cj-pad font-bold">{gettext("Pending trays")}</h2>
        <div class="cj-scroll">
          <table class="cj-table">
            <thead>
              <tr>
                <th>{gettext("Network")}</th>
                <th class="cj-num">{gettext("Trays")}</th>
                <th class="cj-num">{gettext("Waiting to be built")}</th>
                <th class="cj-num">{gettext("Items")}</th>
                <th class="cj-num">{gettext("Oldest")}</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={t <- @trays}>
                <td style="font-family: ui-monospace, monospace">{t.network}</td>
                <td class="cj-num">{t.trays}</td>
                <td class="cj-num">{t.waiting}</td>
                <td class="cj-num">{t.items}</td>
                <td class="cj-num">{age(if t.lag_s > 0, do: t.lag_s * 1_000)}</td>
                <td>
                  <Cajetin.button
                    id={"rebuild-pending-#{t.network}"}
                    phx-click="rebuild_pending"
                    phx-value-network={t.network}
                    quiet
                  >
                    {gettext("Rebuild")}
                  </Cajetin.button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </Layouts.instance>
    """
  end
end
