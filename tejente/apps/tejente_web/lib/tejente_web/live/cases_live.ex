defmodule TejenteWeb.CasesLive do
  @moduledoc """
  Cases (WF32, ADR-082): read only. The cases of the areas the member sees, grouped by area, with the phase each
  is in and who it waits for; one case with its phases and their durations, its history and the diagram of the
  version it follows. Everything comes from the use cases of `cases`, the same the `workflow` tool uses; nothing
  is changed here.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Cases.Application.{Get, Search}
  alias Tejente.Knowledge.ExternalSystems.Application.Names
  alias TejenteWeb.{Cajetin, CaseDiagram, Directory, Format, Layouts, Net, WorkView}
  alias TejenteWeb.Diagrams.CaseSheet

  # the capability that lets the person read the title of each type that hangs from a case (WF72)
  @titles [
    claim: :claim_read,
    document: :document_read,
    pointer: :pointer_read,
    work: :work_read,
    gap: :claim_explore,
    entity: :entity_read
  ]

  # long names are cut here and whole in `case-get`
  @shown 160

  @impl true
  def mount(%{"network" => network}, _session, socket) do
    {:ok,
     socket
     |> attach_hook(:submitted, :handle_event, &again/3)
     |> assign(
       page_title: gettext("Cases"),
       base: "/n/#{network}/cases",
       root: "/n/#{network}",
       names: names(socket),
       submitted: nil,
       cases: [],
       total: 0,
       cursor: nil,
       found: nil,
       id: nil,
       error: nil,
       all: false
     )}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket),
    do: {:noreply, load_case(assign(socket, id: id))}

  def handle_params(params, _uri, socket),
    do: {:noreply, load_list(assign(socket, id: nil, all: params["estado"] == "todos"), nil)}

  @impl true
  def handle_event("more", _, socket),
    do: {:noreply, load_list(socket, socket.assigns.cursor)}

  @impl true
  def handle_info({:network_changed, _}, %{assigns: %{id: nil}} = socket),
    do: {:noreply, load_list(socket, nil)}

  def handle_info({:network_changed, _}, socket), do: {:noreply, load_case(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  # who opens the cases of a form is the network (FM39)
  defp names(socket) do
    socket.assigns.current_actor
    |> Directory.names(socket.assigns.network)
    |> Map.put("system", gettext("The network"))
  end

  # what a form sent is on the page: whatever happens on it, it is read again first
  defp again(_event, _params, %{assigns: %{submitted: nil}} = socket), do: {:cont, socket}

  defp again(_event, _params, socket) do
    socket = load_case(socket)
    if socket.assigns.found, do: {:cont, socket}, else: {:halt, socket}
  end

  # a case shows works: it takes both capabilities
  defp read(socket, use_case, cmd) do
    capability = if Net.can?(socket, :work_read), do: :workflow_read, else: :work_read
    Net.run(socket, capability, use_case, cmd)
  end

  defp load_list(socket, cursor) do
    cmd = if socket.assigns.all, do: %{}, else: %{states: [:open]}
    cmd = if cursor, do: Map.put(cmd, :cursor, cursor), else: cmd

    case read(socket, &Search.run/3, cmd) do
      {:ok, %{cases: cases, total: total, next_cursor: next}} ->
        shown = if cursor, do: socket.assigns.cases ++ cases, else: cases
        assign(socket, cases: shown, total: total, cursor: next, error: nil)

      {:error, error} ->
        assign(socket, cases: [], total: 0, cursor: nil, error: Net.message(error))
    end
  end

  defp load_case(socket) do
    cmd = %{
      id: socket.assigns.id,
      with_diagram: true,
      with_titles: for({type, capability} <- @titles, Net.can?(socket, capability), do: type),
      with_history_titles: true
    }

    case TejenteWeb.Submitted.read(
           socket,
           &read(&1, fn d, actor, cmd -> Get.run(d, actor, cmd) end, cmd)
         ) do
      {socket, :gone} ->
        assign(socket, found: nil, submitted: nil)

      {socket, {:ok, found}} ->
        {found, submitted} = TejenteWeb.Submitted.split(found)

        {:ok, %{names: systems}} =
          read(socket, &Names.run/3, %{ids: Enum.map(found.history, & &1.by)})

        assign(socket,
          found: found,
          submitted: submitted,
          names: Map.merge(socket.assigns.names, systems),
          page_title: found.name,
          error: nil
        )

      {socket, {:error, error}} ->
        assign(socket, found: nil, submitted: nil, error: Net.message(error))
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:cases} {net_assigns(assigns)}>
      <%= if @id do %>
        {detail(assigns)}
      <% else %>
        {index(assigns)}
      <% end %>
    </Layouts.net>
    """
  end

  defp index(assigns) do
    ~H"""
    <Cajetin.page_header
      title={gettext("Cases")}
      intro={
        gettext("In which phase each case stands and who it waits for. Nothing is changed from here.")
      }
    />
    <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>
    <p class="cj-small">
      <.link :if={@all} id="cases-open" patch={@base}>{gettext("Only open cases")}</.link>
      <.link :if={!@all} id="cases-all" patch={@base <> "?estado=todos"}>
        {gettext("Also closed cases")}
      </.link>
    </p>
    <Cajetin.empty :if={@cases == [] and is_nil(@error)}>
      <p><strong>{gettext("No cases.")}</strong></p>
    </Cajetin.empty>
    <section
      :for={{area, cases} <- by_area(@cases)}
      id={"area-#{area}"}
      class="cj-card"
      aria-labelledby={"area-#{area}-title"}
    >
      <h2 id={"area-#{area}-title"} class="cj-key-header">{area}</h2>
      <ul class="cj-case-list">
        <li :for={c <- cases} data-case={c.id} class="cj-key-row">
          <p>
            <.link navigate={"#{@base}/#{c.id}"}><strong>{c.name}</strong></.link>
          </p>
          <p>{marks(%{c: c})}</p>
          <p class="cj-small">{gettext("Phase: %{phase}", phase: c.phase)}</p>
          <p :if={c[:waits_for]} class="cj-small" data-waits>
            {gettext("Waits for %{who}", who: who(c.waits_for, @names))}
          </p>
        </li>
      </ul>
    </section>
    <Cajetin.button :if={@cursor} id="cases-more" quiet phx-click="more">
      {gettext("Show more")}
    </Cajetin.button>
    """
  end

  defp detail(%{found: nil} = assigns) do
    ~H"""
    <Cajetin.page_header title={gettext("Cases")} />
    <Cajetin.notice kind={:error}>! {@error}</Cajetin.notice>
    <p><.link navigate={@base}>{gettext("Back to the cases")}</.link></p>
    """
  end

  defp detail(assigns) do
    ~H"""
    <p class="cj-small"><.link navigate={@base}>{gettext("Back to the cases")}</.link></p>
    <Cajetin.page_header
      title={@found.name}
      intro={
        gettext("%{workflow}, version %{version}, area %{area}",
          workflow: @found.diagram.name,
          version: @found.version,
          area: @found.area
        )
      }
    />
    <section id="case-now" class="cj-card" aria-labelledby="case-now-title">
      <h2 id="case-now-title" class="cj-key-header">{gettext("Where it stands")}</h2>
      <div class="cj-pad">
        <p>{marks(%{c: @found})}</p>
        <p>{gettext("Phase: %{phase}", phase: @found.phase)}</p>
        <p :if={@found[:waits_for]} data-waits>
          {gettext("Waits for %{who}", who: who(@found.waits_for, @names))}
        </p>
        <p :if={@found[:reason]}>{gettext("Reason: %{reason}", reason: @found.reason)}</p>
      </div>
    </section>

    <TejenteWeb.Submitted.section submitted={@submitted} network={@network} />

    <section id="case-attachments" class="cj-card" aria-labelledby="case-attachments-title">
      <h2 id="case-attachments-title" class="cj-key-header">{gettext("Attachments")}</h2>
      <p :if={@found.attachments == []} class="cj-pad">{gettext("Nothing hangs from this case.")}</p>
      <ul :if={@found.attachments != []} class="cj-case-list">
        <li
          :for={a <- @found.attachments}
          data-attachment={a.id}
          data-type={a.type}
          class="cj-key-row cj-today-row"
        >
          <p class="cj-key-meta">{CaseSheet.kind_label(a.type)}</p>
          <p class="cj-attachment-name">
            <.link :if={a.type != :gap} navigate={page(@root, a)}>{label(a)}</.link>
            <span :if={a.type == :gap}>{label(a)}</span>
          </p>
          <p :if={a[:state]} class="cj-small" data-state>
            {gettext("State: %{state}", state: state_label(a.type, a.state))}
          </p>
        </li>
      </ul>
    </section>

    <section class="cj-card" aria-labelledby="case-steps-title">
      <h2 id="case-steps-title" class="cj-key-header">{gettext("Phases reached")}</h2>
      <div class="cj-scroll">
        <table id="case-steps" class="cj-table cj-case-steps">
          <thead>
            <tr>
              <th scope="col">{gettext("Phase")}</th>
              <th scope="col">{gettext("Who")}</th>
              <th scope="col">{gettext("Duration")}</th>
              <th scope="col">{gettext("Outcome")}</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={step <- @found.steps} data-step={step.phase}>
              <td>{step.phase}{if step.visit > 1, do: " (#{step.visit})"}</td>
              <td>{step_who(step, @names)}</td>
              <td data-duration>{duration(step.duration_seconds)}</td>
              <td>
                {outcome(step)}
                <span :if={step[:late]} class="cj-mark cj-warn">! {gettext("late")}</span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>

    <section class="cj-card" aria-labelledby="case-diagram-title">
      <h2 id="case-diagram-title" class="cj-key-header">{gettext("Phases of the workflow")}</h2>
      <div class="cj-pad">
        <CaseDiagram.diagram diagram={@found.diagram} current={@found.state == :open && @found.phase} />
        <p class="cj-small">{gettext("Solid arrows: advance. Dashed arrows: blocked.")}</p>
        <ul id="case-phases">
          <li :for={phase <- @found.diagram.phases}>
            <strong>{phase.name}</strong>: {routes(phase, @names)}
          </li>
        </ul>
      </div>
    </section>

    <section class="cj-card" aria-labelledby="case-history-title">
      <h2 id="case-history-title" class="cj-key-header">{gettext("History")}</h2>
      <ul id="case-history" class="cj-pad">
        <li :for={entry <- @found.history}>
          {Format.datetime(entry.at)} · {name(@names, entry.by)} · {entry_text(entry, @names)}
        </li>
      </ul>
    </section>
    """
  end

  # what is wrong or how it ended, always a symbol and a word
  defp marks(assigns) do
    ~H"""
    <span :if={@c.state == :done} class="cj-mark cj-active" data-mark="done">✓ {gettext("done")}</span>
    <span :if={@c.state == :cancelled} class="cj-mark cj-expired" data-mark="cancelled">
      – {gettext("cancelled")}
    </span>
    <span :if={@c[:delayed]} class="cj-mark cj-warn" data-mark="late">! {gettext("late")}</span>
    <span :if={@c[:blocked]} class="cj-mark cj-error" data-mark="blocked">
      ! {gettext("blocked")}
    </span>
    <span :if={@c[:stalled]} class="cj-mark cj-error" data-mark="stalled">
      ! {gettext("stalled")}
    </span>
    """
  end

  # the areas in the order their first case appears
  defp by_area(cases) do
    grouped = Enum.group_by(cases, & &1.area)
    for area <- cases |> Enum.map(& &1.area) |> Enum.uniq(), do: {area, grouped[area]}
  end

  defp name(names, id), do: Map.get(names, id, id)

  # the title, cut when long; the id of what the person may not read
  defp label(%{title: title}) when is_binary(title) do
    if String.length(title) > @shown, do: cut(title) <> "…", else: title
  end

  defp label(%{id: id}), do: id

  # between words; inside one only when it is so long that little would be left before it
  defp cut(title) do
    whole = title |> String.slice(0, @shown) |> String.replace(~r/\s+\S*$/u, "")

    if String.length(whole) in div(@shown, 2)..(@shown - 1),
      do: whole,
      else: String.slice(title, 0, @shown - 1)
  end

  defp page(root, %{type: :claim, id: id}), do: "#{root}/claims/#{id}"
  defp page(root, %{type: :document, id: id}), do: "#{root}/documents/#{id}"
  defp page(root, %{type: :pointer, id: id}), do: "#{root}/pointers/#{id}"
  defp page(root, %{type: :work, id: id}), do: "#{root}/work/#{id}"
  defp page(root, %{type: :entity, id: id}), do: "#{root}/entities/#{id}"

  defp state_label(:work, state), do: WorkView.state_label(state)
  defp state_label(:gap, :predicted), do: pgettext("gap state", "expected")
  defp state_label(:gap, :open), do: pgettext("gap state", "not yet answered")
  defp state_label(:gap, :proposed), do: pgettext("gap state", "with a proposal")
  defp state_label(:gap, :resolved), do: pgettext("gap state", "answered")
  defp state_label(:gap, :closed), do: pgettext("gap state", "closed")

  defp who(%{role: role}, _names), do: Layouts.role_label([role])
  defp who(%{system: system}, _names), do: system.name
  defp who(%{people: []}, _names), do: gettext("nobody yet")
  defp who(%{people: people}, names), do: Enum.map_join(people, ", ", &name(names, &1))

  defp step_who(step, names) do
    cond do
      step[:assignees] not in [nil, []] -> who(%{people: step.assignees}, names)
      step[:role] -> who(%{role: step.role}, names)
      step[:system] -> who(%{system: step.system}, names)
      step[:closed_by] -> name(names, step.closed_by)
      true -> "—"
    end
  end

  defp outcome(%{outcome: :blocked}), do: gettext("blocked")

  defp outcome(%{outcome: outcome, branch: branch}) when is_binary(branch),
    do: "#{WorkView.state_label(outcome)} (#{CaseDiagram.answer(branch)})"

  defp outcome(%{outcome: outcome}), do: WorkView.state_label(outcome)
  defp outcome(%{state: state}), do: WorkView.state_label(state)
  defp outcome(_step), do: "—"

  defp duration(seconds) when seconds < 3600,
    do: gettext("%{n} min", n: div(seconds, 60))

  defp duration(seconds) when seconds < 86_400, do: gettext("%{n} h", n: div(seconds, 3600))
  defp duration(seconds), do: gettext("%{days} d", days: div(seconds, 86_400))

  # where a phase leads, in words
  defp routes(phase, names) do
    advance =
      case phase do
        %{branches: branches} when is_list(branches) ->
          Enum.map(branches, fn branch ->
            gettext("if %{answer}, %{phase}",
              answer: CaseDiagram.answer(branch.answer),
              phase: branch[:to] || gettext("the case ends")
            )
          end)

        _ ->
          [gettext("then %{phase}", phase: phase[:next] || gettext("the case ends"))]
      end

    blocked =
      case phase do
        %{blocked_exit: exit} when is_binary(exit) ->
          [gettext("if blocked, %{phase}", phase: exit)]

        %{blocked_handoff: %{} = to} ->
          [gettext("if blocked, a handoff to %{who}", who: handoff_to(to, names))]

        _ ->
          []
      end

    Enum.join(advance ++ blocked, "; ")
  end

  defp handoff_to(%{role: role}, names), do: who(%{role: role}, names)
  defp handoff_to(%{person: id}, names), do: name(names, id)

  defp entry_text(%{kind: :started}, _), do: gettext("Case started")

  defp entry_text(%{kind: :phase, detail: d}, _),
    do: gettext("Phase %{phase} opened", phase: d.phase)

  defp entry_text(%{kind: :approved, detail: d}, _),
    do: gettext("Phase %{phase} approved", phase: d.phase)

  defp entry_text(%{kind: :late, detail: d}, _),
    do: gettext("Phase %{phase} is late", phase: d.phase)

  defp entry_text(%{kind: :blocked, detail: d}, _),
    do: gettext("Phase %{phase} blocked: %{reason}", phase: d.phase, reason: d.reason)

  defp entry_text(%{kind: :stalled, detail: d}, _),
    do: gettext("Nobody to do phase %{phase}: the case is stalled", phase: d.phase)

  defp entry_text(%{kind: :resumed, detail: d}, _),
    do: gettext("Case resumed on phase %{phase}", phase: d.phase)

  defp entry_text(%{kind: :upgraded, detail: %{phase_from: from, phase_to: to} = d}, _),
    do:
      gettext("Moved from version %{from} to %{to}; phase %{old} is now %{new}",
        from: d.from,
        to: d.to,
        old: from,
        new: to
      )

  defp entry_text(%{kind: :upgraded, detail: d}, _),
    do: gettext("Moved from version %{from} to %{to}", from: d.from, to: d.to)

  defp entry_text(%{kind: :done}, _), do: gettext("Case finished")

  defp entry_text(%{kind: :cancelled, detail: d}, _),
    do: gettext("Case cancelled: %{reason}", reason: d.reason)

  defp entry_text(%{kind: :attached, detail: d}, _),
    do: gettext("Attached (%{kind}): %{name}", kind: CaseSheet.kind_label(d.type), name: label(d))

  defp entry_text(%{kind: :detached, detail: d}, _),
    do:
      gettext("Taken off (%{kind}): %{name}", kind: CaseSheet.kind_label(d.type), name: label(d))

  defp entry_text(_other, _), do: gettext("Change")
end
