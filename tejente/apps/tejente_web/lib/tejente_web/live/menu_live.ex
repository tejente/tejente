defmodule TejenteWeb.MenuLive do
  @moduledoc """
  The network home (UX3): a grid of tiles that leads to every section the member may use, with a greeting,
  what waits in Decidir and in «Today» and a box that asks Explorar. It only reads: the counts are those of
  `NetScope` and of «Today», and a section the member may not use is not drawn.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Forms.Application.Overview
  alias Tejente.Knowledge.Pending.Application.Today
  alias Tejente.Knowledge.Search.Application.ListPending
  import TejenteWeb.MenuTiles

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
    assign(socket,
      today_count: today_count(socket),
      urgent?: urgent?(socket),
      forms?: forms?(socket)
    )
  end

  # FM33: the entry is only for who has some form to fill in or manage
  defp forms?(socket) do
    case Net.run(socket, :work_read, &Overview.run/3) do
      {:ok, %{fill: fill, managed: managed}} -> fill != [] or managed != []
      _ -> false
    end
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
            :if={@forms?}
            id="forms"
            path={~p"/n/#{@network}/forms"}
            label={gettext("Forms")}
            text={gettext("Send something to an area")}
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
            path={~p"/n/#{@network}/settings"}
            label={pgettext("network menu", "Settings")}
            text={gettext("General, e-mail and AI of the network")}
          />
        </div>
      </section>
    </Layouts.net>
    """
  end
end
