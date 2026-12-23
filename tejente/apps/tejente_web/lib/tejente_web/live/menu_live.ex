defmodule TejenteWeb.MenuLive do
  @moduledoc """
  The network home (UX3): a grid of tiles that leads to every section the member may use, with a greeting,
  what waits in Decidir and in «Today» and a box that asks Explorar. It only reads: the counts are those of
  `NetScope` and of «Today», and a section the member may not use is not drawn.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Pending.Application.Today
  alias Tejente.Knowledge.Search.Application.ListPending
  alias TejenteWeb.{Net, NetworkWelcome, TodayAgents}

  @day 86_400

  # ON19: the address of a network, and only it, gives way to its onboarding while its admin has not ended it
  @impl true
  def mount(%{"network" => network} = params, _session, socket) when map_size(params) == 1 do
    if NetworkWelcome.pending?(socket.assigns),
      do: {:ok, push_navigate(socket, to: ~p"/n/#{network}/welcome")},
      else: mounted(socket)
  end

  def mount(_params, _session, socket), do: mounted(socket)

  defp mounted(socket), do: {:ok, socket |> assign(menu_assigns(socket)) |> load()}

  defp menu_assigns(socket) do
    [
      page_title: gettext("Menu"),
      skills?: Net.can?(socket, :skill_read),
      entities?: Net.can?(socket, :entity_read),
      pointers?: Net.can?(socket, :pointer_read)
    ]
  end

  @impl true
  def handle_info({:network_changed, _}, socket) do
    %{deps: deps, member: member, current_actor: actor} = socket.assigns

    {:noreply,
     socket
     |> assign(documents_count: Net.documents_count(deps, member.id, actor))
     |> load()}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  # Asking here is asking: Explorar counts it as a question of the person (VF2), once.
  @impl true
  def handle_event("ask", %{"q" => question}, socket) do
    case String.trim(question) do
      "" ->
        {:noreply, socket}

      question ->
        {:noreply,
         socket
         |> put_flash(:asked, question)
         |> push_navigate(to: ~p"/n/#{socket.assigns.network}/explore?#{[q: question]}")}
    end
  end

  defp load(socket) do
    assign(socket, today_count: today_count(socket), urgent?: urgent?(socket))
  end

  # The same read as the «Today» screen.
  defp today_count(socket) do
    {agents, available} = TodayAgents.of(socket)

    case Today.run(socket.assigns.member.id, agents, %{available: available}) do
      {:ok, %{total: total}} -> total
      {:error, _} -> 0
    end
  end

  # Only disputes escalate; the first by deadline is the closest one.
  defp urgent?(%{assigns: %{inbox_count: 0}}), do: false

  defp urgent?(socket) do
    cmd = %{kind: :disputes, sort: :deadline, limit: 1}

    case Net.run(socket, :claim_explore, &ListPending.run/3, cmd) do
      {:ok, %{items: [%{escalates_at: %DateTime{} = at}]}} ->
        DateTime.diff(at, DateTime.utc_now()) <= @day

      _ ->
        false
    end
  end

  # ------------------------------------------------------------------ render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:menu} {net_assigns(assigns)}>
      <div class="cj-page-head">
        <h1 class="cj-page-title">{gettext("Hello, %{name}", name: @member_name)}</h1>
        <p id="menu-summary" class="cj-page-intro">
          {ngettext(
            "%{count} item waits in Decide",
            "%{count} items wait in Decide",
            @inbox_count
          )} · {ngettext("%{count} in Today", "%{count} in Today", @today_count)}
        </p>
      </div>

      <form id="menu-search" class="cj-search" phx-submit="ask">
        <label class="cj-sr-only" for="menu-q">{gettext("Question")}</label>
        <input
          id="menu-q"
          name="q"
          autocomplete="off"
          placeholder={gettext("Ask what the network knows")}
        />
        <button type="submit">{gettext("Search")}</button>
      </form>

      <section id="group-day" class="cj-menu-group" aria-labelledby="group-day-title">
        <h2 id="group-day-title" class="cj-menu-title">{gettext("Your day")}</h2>
        <div class="cj-menu-grid cj-menu-day">
          <.tile
            id="today"
            path={~p"/n/#{@network}/today"}
            label={gettext("Today")}
            text={gettext("What waits for you today")}
            count={@today_count}
          />
          <.tile
            id="decide"
            path={~p"/n/#{@network}/decide"}
            label={gettext("Decide")}
            text={gettext("Proposals waiting for your decision")}
            count={@inbox_count}
            warning={@urgent? && gettext("Escalates in less than a day")}
          />
          <.tile
            id="connect"
            path={~p"/n/#{@network}/connect"}
            label={gettext("Connect")}
            text={gettext("Connect your agent")}
          />
          <.tile
            id="activity"
            path={~p"/n/#{@network}/activity"}
            label={gettext("Activity")}
            text={gettext("What the agents did")}
          />
        </div>
      </section>

      <section id="group-knows" class="cj-menu-group" aria-labelledby="group-knows-title">
        <h2 id="group-knows-title" class="cj-menu-title">{gettext("What the network knows")}</h2>
        <div class="cj-menu-grid">
          <.tile
            id="claims"
            path={~p"/n/#{@network}/claims"}
            label={gettext("Claims")}
            text={gettext("Every claim, with filters")}
          />
          <.tile
            id="documents"
            path={~p"/n/#{@network}/documents"}
            label={gettext("Documents")}
            text={gettext("Documents of the network")}
            count={@documents_count}
          />
          <.tile
            :if={@work_count}
            id="work"
            path={~p"/n/#{@network}/work"}
            label={gettext("Work")}
            text={gettext("Works and their state")}
            count={@work_count}
          />
          <.tile
            :if={@work_count}
            id="cases"
            path={~p"/n/#{@network}/cases"}
            label={gettext("Cases")}
            text={gettext("Cases of the workflows")}
          />
          <.tile
            :if={@skills?}
            id="skills"
            path={~p"/n/#{@network}/skills"}
            label="Skills"
            text={gettext("Skills to install in your agent")}
          />
          <.tile
            :if={@entities?}
            id="entities"
            path={~p"/n/#{@network}/entities"}
            label={gettext("Entities")}
            text={gettext("People, companies and things")}
          />
          <.tile
            :if={@pointers?}
            id="pointers"
            path={~p"/n/#{@network}/pointers"}
            label={gettext("Pointers")}
            text={gettext("Live data the network points to")}
          />
          <.tile
            id="secrets"
            path={~p"/n/#{@network}/secrets"}
            label={gettext("Secrets")}
            text={gettext("Secrets kept in custody")}
          />
          <.tile
            id="contribute"
            path={~p"/n/#{@network}/contribute"}
            label={gettext("Contribute")}
            text={gettext("Add knowledge without an agent")}
          />
        </div>
      </section>

      <section
        :if={@admin}
        id="group-admin"
        class="cj-menu-group cj-menu-admin"
        aria-labelledby="group-admin-title"
      >
        <h2 id="group-admin-title" class="cj-menu-title">{gettext("Administration")}</h2>
        <div class="cj-menu-grid">
          <.tile
            id="admin"
            path={~p"/n/#{@network}/admin"}
            label={gettext("Administer the network")}
            text={gettext("Areas · Members · Roles · Agents · Costs")}
          />
          <.tile
            id="settings"
            path={~p"/n/#{@network}/settings/network"}
            label={gettext("Network settings")}
            text={gettext("Name, language and limits")}
          />
        </div>
      </section>
    </Layouts.net>
    """
  end

  attr :id, :string, required: true
  attr :path, :string, required: true
  attr :label, :string, required: true
  attr :text, :string, required: true
  attr :count, :integer, default: 0
  attr :warning, :any, default: nil

  defp tile(assigns) do
    ~H"""
    <.link id={"tile-" <> @id} class="cj-menu-tile" navigate={@path}>
      <span class="cj-menu-icon"><.icon name={@id} /></span>
      <span class="cj-menu-body">
        <span class="cj-menu-name">
          {@label} <span :if={@count > 0} class="cj-count">{@count}</span>
        </span>
        <span class="cj-menu-text">{@text}</span>
        <span :if={@warning} class="cj-menu-warning">! {@warning}</span>
      </span>
    </.link>
    """
  end

  # 24×24 line drawings; the tile's text is its name, so they say nothing to a screen reader.
  @icons %{
    "today" => "M4 6h16v14H4z M4 10h16 M8 3v4 M16 3v4",
    "decide" => "M4 4h16v16H4z M8 12l3 3 5-6",
    "connect" => "M9 3v6 M15 3v6 M6 9h12v3a6 6 0 0 1-12 0z M12 18v3",
    "activity" => "M3 12h4l3-7 4 14 3-7h4",
    "claims" => "M5 4h14v16H5z M9 9h6 M9 13h6 M9 17h3",
    "documents" => "M6 3h8l4 4v14H6z M14 3v4h4",
    "work" => "M3 8h18v12H3z M9 8V4h6v4 M3 13h18",
    "cases" => "M3 6h7l2 2h9v11H3z",
    "skills" => "M12 3l2.5 6 6.5.5-5 4 1.5 6.5-5.5-3.5-5.5 3.5L8 13.5l-5-4 6.5-.5z",
    "entities" => "M9 5a3 3 0 1 0 0 6a3 3 0 0 0 0-6z M3 20v-2a5 5 0 0 1 12 0v2 M16 8h5 M16 12h5",
    "pointers" => "M7 17L17 7 M9 7h8v8 M5 5v14h14",
    "secrets" => "M5 11h14v10H5z M8 11V7a4 4 0 0 1 8 0v4",
    "contribute" => "M4 4h16v16H4z M12 8v8 M8 12h8",
    "admin" => "M4 6h16 M4 12h16 M4 18h16 M9 4v4 M15 10v4 M8 16v4",
    "settings" =>
      "M12 8a4 4 0 1 0 0 8a4 4 0 0 0 0-8z M12 2v4 M12 18v4 M2 12h4 M18 12h4 M5 5l3 3 M16 16l3 3 M19 5l-3 3 M8 16l-3 3"
  }

  attr :name, :string, required: true

  defp icon(assigns) do
    assigns = assign(assigns, path: Map.fetch!(@icons, assigns.name))

    ~H"""
    <svg
      width="28"
      height="28"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      stroke-width="1.8"
      aria-hidden="true"
      focusable="false"
    >
      <path d={@path} />
    </svg>
    """
  end
end
