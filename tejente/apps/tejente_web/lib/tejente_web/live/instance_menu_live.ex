defmodule TejenteWeb.InstanceMenuLive do
  @moduledoc """
  The home of the platform accounts (WB20, canvas `MenuInstancia`): a grid of tiles, each only for who may use
  what it leads to, and that these accounts belong to no network.
  """
  use TejenteWeb, :live_view

  import TejenteWeb.MenuTiles

  alias Tejente.Shared.Authorization

  @impl true
  def mount(_params, _session, socket) do
    can? = &Authorization.allowed?(socket.assigns.current_actor, &1)

    {:ok,
     assign(socket,
       page_title: gettext("Menu"),
       networks?: can?.("networks.network.list"),
       costs?: can?.("knowledge.ai_cost.read"),
       outbox?: can?.("ops.outbox.manage"),
       mail?: can?.("ops.mail.read")
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.instance flash={@flash} active={:menu} {header_assigns(assigns)}>
      <div class="cj-page-head">
        <h1 class="cj-page-title">{gettext("Good morning, %{name}", name: @account_name)}</h1>
      </div>

      <section
        :if={@networks? or @costs? or @outbox?}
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
          />
          <.tile
            :if={@costs?}
            id="ai-costs"
            path={~p"/admin/ai-costs"}
            label={gettext("AI costs")}
            text={gettext("What each network spends this month and its budget")}
          />
          <.tile
            :if={@outbox?}
            id="outbox"
            path={~p"/outbox"}
            label={gettext("Event delivery")}
            text={gettext("Outboxes, lag and failed events")}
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
end
