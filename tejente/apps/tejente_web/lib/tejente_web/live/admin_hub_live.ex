defmodule TejenteWeb.AdminHubLive do
  @moduledoc """
  The admin hub of a network (AH1, AH2; design `Admin`): one page, `/n/:network/admin`, with the tabs Áreas,
  Miembros, Roles, Agentes and Costes (`?tab=`). Only the admin of the network gets in (`NetScope :admin`). Each tab is
  a live component under `AdminHub`; the hub only chooses which one is open and tells it to reload when the
  network changes. The old addresses of those screens redirect here (`LegacyRedirectController`).
  """
  use TejenteWeb, :live_view

  alias TejenteWeb.AdminHub.{AgentsTab, AreasTab, CostsTab, MembersTab, RolesTab}

  @tabs [
    areas: AreasTab,
    members: MembersTab,
    roles: RolesTab,
    agents: AgentsTab,
    costs: CostsTab
  ]
  @names Map.new(@tabs, fn {tab, _} -> {Atom.to_string(tab), tab} end)

  @impl true
  def mount(_params, _session, socket),
    do:
      {:ok,
       assign(socket, page_title: gettext("Administer the network"), tab: :areas, tabs: @tabs)}

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, assign(socket, tab: Map.get(@names, params["tab"], :areas))}

  @impl true
  def handle_info({:domain_event, _}, socket), do: {:noreply, refresh(socket)}
  def handle_info({:network_changed, _}, socket), do: {:noreply, refresh(socket)}

  # those who wait since an import were invited, corrected or discarded: the tables around them change
  def handle_info(:awaiting_changed, socket), do: {:noreply, refresh(socket)}

  def handle_info({:invitation_sent, actor_id, sent}, %{assigns: %{tab: :members}} = socket) do
    Phoenix.LiveView.send_update(TejenteWeb.AdminHub.AwaitingMembers,
      id: "awaiting-members",
      delivered: {actor_id, sent}
    )

    {:noreply, socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  # the open tab reloads its own data
  defp refresh(socket) do
    module = Keyword.fetch!(@tabs, socket.assigns.tab)
    Phoenix.LiveView.send_update(module, id: "tab-#{socket.assigns.tab}", refresh: true)
    socket
  end

  defp module(tab), do: Keyword.fetch!(@tabs, tab)

  # the labels are functions, not module attributes: they are translated when the page is drawn
  defp tab_label(:areas), do: gettext("Areas")
  defp tab_label(:members), do: gettext("Members")
  defp tab_label(:roles), do: gettext("Roles")
  defp tab_label(:agents), do: gettext("Agents")
  defp tab_label(:costs), do: gettext("Costs")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <TejenteWeb.Cajetin.page_header
        title={gettext("Administer %{network}", network: @network_name)}
        intro={gettext("Who is in, who answers for each area and what it costs.")}
      >
        <:actions>
          <.link id="network-settings" navigate={"/n/#{@network}/settings/network"}>{gettext(
            "Network settings"
          )}</.link>
        </:actions>
      </TejenteWeb.Cajetin.page_header>

      <nav id="admin-tabs" class="cj-tabs" aria-label={gettext("Administration")}>
        <.link
          :for={{tab, _module} <- @tabs}
          id={"tab-#{tab}"}
          class="cj-tab"
          patch={"/n/#{@network}/admin?tab=#{tab}"}
          aria-current={if @tab == tab, do: "page"}
        >{tab_label(tab)}</.link>
      </nav>

      <div id={"tab-panel-#{@tab}"}>
        <.live_component
          module={module(@tab)}
          id={"tab-#{@tab}"}
          network={@network}
          network_name={@network_name}
          current_actor={@current_actor}
          member={@member}
          read_only={@read_only}
          scope={@deps.scope}
        />
      </div>
    </Layouts.net>
    """
  end
end
