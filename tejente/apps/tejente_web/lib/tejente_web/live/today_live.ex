defmodule TejenteWeb.TodayLive do
  @moduledoc """
  «Today» (PN22): what waits for the person, the sum of what waits for each of their agents, grouped by type
  and ordered as `pending`, with the agent of each item. Read only: nothing is decided or acknowledged here;
  each item leads to where it is seen and says which call of an agent closes it.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Pending.Application.Today
  alias TejenteWeb.{Cajetin, Directory, Format, TodayAgents}
  alias TejenteWeb.Diagrams.Words

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("Today"),
       names: Directory.names(socket.assigns.current_actor, socket.assigns.network)
     )
     |> load()}
  end

  @impl true
  def handle_info({:network_changed, _}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp load(socket) do
    {agents, available} = TodayAgents.of(socket)

    today =
      case Today.run(socket.assigns.member.id, agents, %{available: available}) do
        {:ok, today} -> today
        {:error, _} -> nil
      end

    assign(socket, today: today, agents: Enum.map(agents, & &1.key))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:today} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("Today")}
        intro={gettext("What waits for you and your agents. Nothing is decided from here.")}
      />

      <Cajetin.notice :if={is_nil(@today)} kind={:error}>
        ! {gettext("The action could not be completed.")}
      </Cajetin.notice>

      <Cajetin.empty :if={@agents == []}>
        <p><strong>{gettext("You have no agent connected to this network.")}</strong></p>
        <p>
          <.link navigate={~p"/n/#{@network}/connect"}>{gettext("Connect an agent")}</.link>
        </p>
      </Cajetin.empty>

      <Cajetin.empty :if={(@agents != [] and @today) && @today.total == 0}>
        <p><strong>{gettext("Nothing pending.")}</strong></p>
      </Cajetin.empty>

      <p :if={@today && @today.total > 0} id="today-total" class="cj-small">
        {ngettext("%{shown} item", "%{shown} items", @today.total, shown: Format.number(@today.total))}
      </p>

      <section
        :for={group <- (@today && @today.groups) || []}
        id={"today-#{group.type}"}
        class="cj-card cj-today"
        aria-labelledby={"today-#{group.type}-title"}
      >
        <h2 id={"today-#{group.type}-title"} class="cj-key-header">
          {heading(group.type)} <span class="cj-count">{group.total}</span>
        </h2>
        <ul class="cj-today-list">
          <li
            :for={{%{item: item, via: via}, index} <- Enum.with_index(group.items)}
            id={"today-#{item.type}-#{item.id}-#{index}"}
            class="cj-key-row cj-today-row"
          >
            <p class="cj-today-title">
              <.link navigate={where(@network, item.view.open)}>{title(item.view, @names)}</.link>
            </p>
            <p :if={item.view.label != :skill_update} class="cj-today-text">{item.view.text}</p>
            <p :if={item.view[:systems]} class="cj-today-text" data-systems>
              {Words.systems(item.view.systems)}
            </p>
            <p class="cj-small">
              <span class="cj-today-via">
                {gettext("Agent: %{names}", names: Enum.join(via, ", "))}
              </span>
              <span :if={item.since}>
                · {gettext("since %{date}", date: Format.date(item.since))}
              </span>
              <span :if={item.expires_at && item.view.label != :late_work}>
                · {gettext("lapses %{date}", date: Format.date(item.expires_at))}
              </span>
              <span :if={item.expires_at && item.view.label == :late_work}>
                · {gettext("due %{date}", date: Format.date(item.expires_at))}
              </span>
            </p>
            <p class="cj-small">
              {gettext("Your agent closes it with %{call}.",
                call: "#{item.closes_with.tool} #{item.closes_with.action}"
              )}
            </p>
          </li>
        </ul>
        <p :if={group.total > length(group.items)} class="cj-key-row cj-small">
          {ngettext("And %{count} more.", "And %{count} more.", group.total - length(group.items))}
        </p>
      </section>
    </Layouts.net>
    """
  end

  # Where each thing is seen; most are closed by an agent, a decision also on the Decide screen.
  defp where(network, {:decide, nil}), do: "/n/#{network}/decide"
  defp where(network, {:decide, kind}), do: "/n/#{network}/decide?tipo=#{kind}"
  defp where(network, {:claim, id}), do: "/n/#{network}/claims/#{id}"
  defp where(network, {:work, id}), do: "/n/#{network}/work/#{id}"
  defp where(network, {:document, id}), do: "/n/#{network}/documents/#{id}"
  defp where(network, {:pointer, id}), do: "/n/#{network}/pointers/#{id}"
  defp where(network, {:gap, _id}), do: "/n/#{network}/decide?tipo=sin-respuesta"
  defp where(network, {:form, id}), do: "/n/#{network}/forms?form=#{id}"
  defp where(network, {:skill, _id}), do: "/n/#{network}/skills"
  defp where(network, {:access_request, _id}), do: "/n/#{network}/decide"
  defp where(network, {:case, id}), do: "/n/#{network}/cases/#{id}"
  defp where(network, {:area, _id}), do: "/n/#{network}/explore"

  defp heading(:decision), do: gettext("Decisions")
  defp heading(:handoff), do: gettext("Handoffs")
  defp heading(:expiring), do: gettext("Expiring")
  defp heading(:gap), do: gettext("Unanswered questions")
  defp heading(:work), do: gettext("Works")
  defp heading(:document), do: gettext("Documents")
  defp heading(:skill_update), do: gettext("Outdated skills")
  defp heading(:access), do: gettext("Access requests")
  defp heading(:pointer), do: gettext("Pointers")
  defp heading(:workflow), do: gettext("Workflows")
  defp heading(:case), do: gettext("Stuck cases")
  defp heading(:form), do: gettext("Forms")

  defp name(names, id), do: Map.get(names, id, id)

  defp title(%{label: :proposal}, _), do: gettext("Proposal")
  defp title(%{label: :change}, _), do: gettext("Change")
  defp title(%{label: :move}, _), do: gettext("Move")
  defp title(%{label: :dispute}, _), do: gettext("Dispute")
  defp title(%{label: :gap}, _), do: gettext("Unanswered question")
  defp title(%{label: :expiring}, _), do: gettext("Expired or about to expire")
  defp title(%{label: :work}, _), do: gettext("Work assigned")
  defp title(%{label: :late_work}, _), do: gettext("Late work")
  defp title(%{label: :document}, _), do: gettext("Document to download")
  defp title(%{label: :pointer_proposal}, _), do: gettext("Pointer proposal")
  defp title(%{label: :pointer_change}, _), do: gettext("Change of pointer instructions")
  defp title(%{label: :pointer_broken}, _), do: gettext("Broken pointer")
  defp title(%{label: :pointer_stale}, _), do: gettext("Pointer not verified in time")
  defp title(%{label: :workflow_proposal}, _), do: gettext("Workflow proposal")
  defp title(%{label: :workflow_change}, _), do: gettext("Change of workflow")
  defp title(%{label: :case_stalled}, _), do: gettext("Stalled case")
  defp title(%{label: :case_stopped}, _), do: gettext("Case stopped without advancing")

  defp title(%{label: :form, count: count}, _),
    do: ngettext("%{count} submission waiting", "%{count} submissions waiting", count)

  defp title(%{label: :handoff, by: by}, names),
    do: gettext("Handoff from %{name}", name: name(names, by))

  defp title(%{label: :reply, by: by}, names),
    do: gettext("Reply from %{name}", name: name(names, by))

  defp title(%{label: :access, by: by, level: :propose, area: area}, names),
    do:
      gettext("%{name} asks to propose in the area %{area}",
        name: name(names, by),
        area: area
      )

  defp title(%{label: :access, by: by, area: area}, names),
    do: gettext("%{name} asks to read the area %{area}", name: name(names, by), area: area)

  defp title(%{label: :skill_update, text: skill, from: from, to: to}, _),
    do:
      gettext("Skill %{name}: %{from} installed, %{to} approved",
        name: skill,
        from: from,
        to: to
      )
end
