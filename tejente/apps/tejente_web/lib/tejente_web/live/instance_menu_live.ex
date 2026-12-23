defmodule TejenteWeb.InstanceMenuLive do
  @moduledoc """
  The home of the platform accounts (WB20, canvas `MenuInstancia`): a grid of tiles, each only for who may use
  what it leads to, and that these accounts belong to no network. Above them the state of the instance (WB21)
  and on them what needs attention (WB22), read when the page opens. It runs no system check (WB23).
  """
  use TejenteWeb, :live_view

  import TejenteWeb.MenuTiles

  alias Tejente.Shared.Authorization
  alias TejenteWeb.{BuildInfo, Costs, InstanceOverview}
  alias TejenteWeb.Setup.LastRun

  @impl true
  def mount(_params, session, socket) do
    can? = &Authorization.allowed?(socket.assigns.current_actor, &1)

    {:ok,
     assign(socket,
       page_title: gettext("Menu"),
       networks?: can?.("networks.network.list"),
       costs?: can?.("knowledge.ai_cost.read"),
       outbox?: can?.("ops.outbox.manage"),
       mail?: can?.("ops.mail.read"),
       system?: can?.("networks.network.create"),
       last_check: LastRun.get(LastRun.key(session)),
       version: version(BuildInfo.info()),
       state: InstanceOverview.read(socket.assigns.current_actor)
     )}
  end

  defp version(%{full: full, commit: nil}), do: {full, nil}
  defp version(%{full: full, commit: commit}), do: {full, String.slice(commit, 0, 7)}

  defp networks_note(%{without_admin: 0}), do: {:ok, gettext("all have an administrator")}

  defp networks_note(%{without_admin: n}),
    do:
      {:warn,
       ngettext(
         "%{count} network without an administrator",
         "%{count} networks without an administrator",
         n
       )}

  defp costs_note(%{status: :ok}), do: {:ok, gettext("all within budget")}

  defp costs_note(%{status: :warn, network: network, share: share, count: 1}),
    do:
      {:warn,
       gettext("%{network} at %{share} of its budget",
         network: network,
         share: Costs.percent(share)
       )}

  defp costs_note(%{status: :warn, network: network, share: share, count: count}),
    do:
      {:warn,
       gettext("%{network} at %{share} of its budget and %{more} more",
         network: network,
         share: Costs.percent(share),
         more: count - 1
       )}

  defp costs_note(%{status: :over, network: network, count: 1}),
    do: {:bad, gettext("%{network} over its budget", network: network)}

  defp costs_note(%{status: :over, network: network, count: count}),
    do:
      {:bad,
       gettext("%{network} over its budget and %{more} more", network: network, more: count - 1)}

  defp events_note(0), do: {:ok, gettext("on time")}
  defp events_note(n), do: {:bad, ngettext("%{count} failed", "%{count} failed", n)}

  defp check_note(nil), do: {:none, gettext("Run the check")}

  defp check_note(%{ok: total, total: total}),
    do: {:ok, gettext("%{ok} of %{total} in order", ok: total, total: total)}

  defp check_note(%{ok: ok, total: total}),
    do: {:warn, ngettext("%{count} needs attention", "%{count} need attention", total - ok)}

  # the line under the greeting; `nil` for who sees none of the three sources
  defp summary(%{networks: nil, budget: nil, failed_events: nil}), do: nil

  defp summary(state) do
    case notices(state) do
      [] ->
        gettext("All in order.")

      notices ->
        ngettext(
          "There is %{count} notice: %{notices}.",
          "There are %{count} notices: %{notices}.",
          length(notices),
          notices: sentence_list(notices)
        )
    end
  end

  defp notices(state),
    do:
      Enum.reject(
        [
          networks_notice(state.networks),
          budget_notice(state.budget),
          events_notice(state.failed_events)
        ],
        &is_nil/1
      )

  defp networks_notice(%{without_admin: n}) when n > 0,
    do:
      ngettext(
        "a network without an administrator",
        "%{count} networks without an administrator",
        n
      )

  defp networks_notice(_), do: nil

  defp budget_notice(%{status: :over, count: n}),
    do: ngettext("a network over its budget", "%{count} networks over their budget", n)

  defp budget_notice(%{status: :warn, count: n}),
    do: ngettext("a budget nearly spent", "%{count} budgets nearly spent", n)

  defp budget_notice(_), do: nil

  defp events_notice(n) when is_integer(n) and n > 0,
    do: ngettext("an event that was not delivered", "%{count} events that were not delivered", n)

  defp events_notice(_), do: nil

  defp sentence_list([one]), do: one

  defp sentence_list(many) do
    {first, [last]} = Enum.split(many, -1)
    gettext("%{first} and %{last}", first: Enum.join(first, ", "), last: last)
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :summary, summary(assigns.state))

    ~H"""
    <Layouts.instance flash={@flash} active={:menu} {header_assigns(assigns)}>
      <div class="cj-page-head">
        <div>
          <h1 class="cj-page-title">{gettext("Good morning, %{name}", name: @account_name)}</h1>
          <p :if={@summary} id="instance-summary" class="cj-page-intro">{@summary}</p>
        </div>
      </div>

      <div
        id="instance-state"
        class="cj-state"
        role="group"
        aria-label={gettext("State of the instance")}
      >
        <.cell id="version" label={gettext("Version")}>
          {elem(@version, 0)}
          <span :if={elem(@version, 1)}>· <code>{elem(@version, 1)}</code></span>
        </.cell>
        <.cell :if={@state.networks} id="networks" label={gettext("Networks")}>
          {ngettext("%{count} in use", "%{count} in use", @state.networks.in_use)} · {ngettext(
            "%{count} suspended",
            "%{count} suspended",
            @state.networks.suspended
          )}
        </.cell>
        <.cell
          :if={not is_nil(@state.mail?)}
          id="mail"
          label={gettext("Mail")}
          kind={if @state.mail?, do: :ok, else: :warn}
        >
          {if @state.mail?,
            do: "✓ " <> gettext("configured"),
            else: "! " <> gettext("not configured")}
        </.cell>
        <.cell
          :if={@state.failed_events}
          id="events"
          label={gettext("Events")}
          kind={if @state.failed_events == 0, do: :ok, else: :bad}
        >
          {if @state.failed_events == 0, do: "✓", else: "×"} {elem(
            events_note(@state.failed_events),
            1
          )}
        </.cell>
      </div>

      <section
        :if={@networks? or @costs? or @outbox? or @system?}
        id="group-instance"
        class="cj-menu-group"
        aria-labelledby="group-instance-title"
      >
        <h2 id="group-instance-title" class="cj-menu-title">{gettext("The instance")}</h2>
        <div class="cj-menu-grid cj-menu-big">
          <.tile
            :if={@networks?}
            id="networks"
            path={~p"/admin/networks"}
            label={gettext("Networks")}
            text={gettext("Create, suspend, export and delete networks")}
            note={networks_note(@state.networks)}
          />
          <.tile
            :if={@costs?}
            id="ai-costs"
            path={~p"/admin/ai-costs"}
            label={gettext("AI costs")}
            text={gettext("What each network spends this month and its budget")}
            note={costs_note(@state.budget)}
          />
          <.tile
            :if={@outbox?}
            id="outbox"
            path={~p"/outbox"}
            label={gettext("Event delivery")}
            text={gettext("Outboxes, lag and failed events")}
            note={events_note(@state.failed_events)}
          />
          <.tile
            :if={@system?}
            id="system"
            path={~p"/admin/system"}
            label={gettext("System check")}
            text={gettext("Database, storage, mail and AI, whenever you want")}
            note={check_note(@last_check)}
          />
        </div>
      </section>

      <section
        :if={@mail?}
        id="group-settings"
        class="cj-menu-group"
        aria-labelledby="group-settings-title"
      >
        <h2 id="group-settings-title" class="cj-menu-title">
          {pgettext("instance menu", "Settings")}
        </h2>
        <div class="cj-menu-grid">
          <.tile
            id="settings"
            path={~p"/admin/settings"}
            label={pgettext("instance menu", "Settings")}
            text={gettext("Mail of the instance: state and test mail")}
          />
        </div>
      </section>

      <p id="instance-note" class="cj-menu-note">
        {gettext(
          "This account is not a member of any network: it does not read their claims or decide in them. Use your member account for that."
        )}
      </p>
    </Layouts.instance>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :kind, :atom, default: nil
  slot :inner_block, required: true

  defp cell(assigns) do
    ~H"""
    <div id={"state-" <> @id} class="cj-state-cell">
      <span class="cj-label">{@label}</span>
      <strong class={@kind && "cj-state-#{@kind}"}>{render_slot(@inner_block)}</strong>
    </div>
    """
  end
end
