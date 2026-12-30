defmodule TejenteWeb.WorkLive do
  @moduledoc """
  Trabajo (request 17, WK13–WK15, mock-up `design/work-mockup.html`): the list and the board of the works of
  the areas the member sees, and the detail of one work with its actions. Everything goes through the
  `work` use cases, the same ones the MCP tool uses, so the rules (who changes, who assigns, forbidden data,
  suspended network) are those of the core; the buttons only follow them to be shown when they will work.

  What a work waits for (SPRINT-145, WK40–WK47) is only what `Get` and `Search` answer. Starting a work that
  waits is asked by the core, not by the button: every start goes with what the person was shown (`confirm`,
  nil for none), so a screen left open or a forged event is asked too.
  """
  use TejenteWeb, :live_view

  alias Phoenix.LiveView.JS
  alias Tejente.Knowledge.ExternalSystems.Application.Names
  alias Tejente.Knowledge.Handoffs.Application.Inbox
  alias Tejente.Knowledge.Subscriptions.Application.ListAreas

  alias Tejente.Knowledge.Work.Application.{
    AddNote,
    Close,
    Create,
    Get,
    RemoveNote,
    Search,
    Update
  }

  alias Tejente.Knowledge.Work.Domain.WorkNote
  alias TejenteWeb.{Cajetin, Directory, Format, Net, WorkView}

  @filters ~w(q area estado quien prio vista)
  @page 20
  @notes 10

  @impl true
  def mount(%{"network" => network}, _session, socket) do
    {:ok,
     socket
     |> attach_hook(:moved, :handle_event, &forget_moved/3)
     |> attach_hook(:submitted, :handle_event, &again/3)
     |> assign(
       page_title: gettext("Work"),
       base: "/n/#{network}/work",
       dialog: nil,
       confirm: nil,
       confirm_changed: false,
       done: false,
       moved: false,
       error: nil,
       info: nil,
       work: nil,
       submitted: nil,
       handoffs: %{},
       notes: [],
       notes_total: 0,
       notes_cursor: nil,
       systems: %{},
       draft: "",
       note_error: nil,
       works: [],
       total: 0,
       overdue: 0,
       cursor: nil,
       board: %{},
       creating: false,
       created: nil,
       form: blank_form(),
       errors: %{},
       names: Directory.names(socket.assigns.current_actor, socket.assigns.network),
       open: nil,
       now: DateTime.utc_now(),
       areas: areas(socket),
       filters: %{},
       can_write: writable?(socket)
     )}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket),
    do:
      {:noreply,
       socket
       |> assign(dialog: nil, confirm: nil, error: nil, info: nil, done: false, moved: false)
       |> load_detail(id)}

  def handle_params(params, _uri, socket) do
    filters = params |> Map.take(@filters) |> Map.reject(fn {_, v} -> v in [nil, ""] end)
    creating = socket.assigns.can_write and (params["nuevo"] == "1" or socket.assigns.creating)

    socket =
      assign(socket,
        filters: filters,
        work: nil,
        submitted: nil,
        open: nil,
        error: nil,
        info: nil,
        created: nil,
        creating: creating
      )

    {:noreply, load_list(socket)}
  end

  @impl true
  def handle_info({:network_changed, _}, socket), do: {:noreply, reload(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp reload(%{assigns: %{work: %{id: id}}} = socket), do: load_detail(socket, id)
  defp reload(socket), do: load_list(socket)

  # Who can be assigned: the members of the network, by name.
  # ---------------------------------------------------------------- list and board

  defp load_list(socket) do
    if socket.assigns.filters["vista"] == "tablero",
      do: load_board(socket),
      else: load_page(socket, nil)
  end

  defp load_page(socket, cursor) do
    cmd = search_cmd(socket.assigns.filters, socket.assigns.member.id)
    cmd = if cursor, do: Map.put(cmd, :cursor, cursor), else: cmd

    case Net.run(socket, :work_read, &Search.run/3, cmd) do
      {:ok, %{works: works, total: total, overdue: overdue} = result} ->
        next = result[:next_cursor]

        shown = if cursor, do: socket.assigns.works ++ works, else: works

        assign(socket,
          works: shown,
          total: total,
          overdue: overdue,
          cursor: next,
          now: DateTime.utc_now()
        )

      {:error, error} ->
        assign(socket, works: [], total: 0, overdue: 0, cursor: nil, error: Net.message(error))
    end
  end

  defp load_board(socket) do
    base = search_cmd(socket.assigns.filters, socket.assigns.member.id)

    board =
      for {key, states} <- [
            open: [:open],
            in_progress: [:in_progress],
            blocked: [:blocked],
            closed: WorkView.closed()
          ],
          into: %{} do
        case Net.run(socket, :work_read, &Search.run/3, Map.put(base, :states, states)) do
          {:ok, %{works: works, total: total}} -> {key, %{works: works, total: total}}
          _ -> {key, %{works: [], total: 0}}
        end
      end

    assign(socket, board: board, now: DateTime.utc_now())
  end

  defp search_cmd(filters, me) do
    %{limit: @page, states: states(filters["estado"]), sort: :due, with_overdue: true}
    |> put(:text, filters["q"])
    |> put(:areas, filters["area"] && [filters["area"]])
    |> put(:assignee, filters["quien"] == "yo" && "me")
    |> put(:author, filters["quien"] == "mios" && me)
    |> put(:unassigned, filters["quien"] == "nadie")
    |> put(:priority, filters["prio"] && String.to_existing_atom(filters["prio"]))
  end

  defp put(cmd, _key, value) when value in [nil, false, ""], do: cmd
  defp put(cmd, key, value), do: Map.put(cmd, key, value)

  defp states(nil), do: WorkView.standing()
  defp states("todos"), do: WorkView.states()
  defp states(state), do: [String.to_existing_atom(state)]

  defp areas(socket) do
    case Net.run(socket, :area_read, &ListAreas.run/3, %{depth: 5}) do
      {:ok, areas} -> flatten(areas)
      _ -> []
    end
  end

  defp flatten(areas),
    do: Enum.flat_map(areas, &[&1.id | flatten(Map.get(&1, :children) || [])])

  # ---------------------------------------------------------------- detail

  defp load_detail(socket, id) do
    read = &Net.run(&1, :work_read, fn d, actor, cmd -> Get.run(d, actor, cmd) end, %{id: id})

    case TejenteWeb.Submitted.read(socket, read) do
      {socket, :gone} ->
        assign(socket, work: nil, submitted: nil)

      {socket, {:ok, work}} ->
        {work, submitted} = TejenteWeb.Submitted.split(work)

        socket
        |> load_notes(work)
        |> name_systems(work)
        |> assign(
          work: work,
          submitted: submitted,
          handoffs: handoffs(socket, id),
          now: DateTime.utc_now(),
          page_title: work.title
        )

      {socket, {:error, error}} ->
        socket
        |> assign(work: nil, submitted: nil, error: Net.message(error))
        |> push_patch(to: socket.assigns.base)
    end
  end

  # the systems that wrote in the work, by id: its page names them (XP2)
  defp name_systems(socket, work) do
    ids =
      [work.author | Enum.map(work.history, & &1.by)] ++
        Enum.map(socket.assigns.notes, & &1.author)

    {:ok, %{names: names}} = Names.run(socket.assigns.deps, socket.assigns.member.id, %{ids: ids})
    # who opens the cases of a form is the network (FM39)
    assign(socket, systems: Map.put(names, "system", gettext("The network")))
  end

  # The newest notes; on a reload, as many as were shown plus those that arrived, and the draft stays.
  defp load_notes(%{assigns: %{work: %{id: id}}} = socket, %{id: id} = work) do
    %{notes: shown, notes_total: total} = socket.assigns
    want = max(length(shown) + work.notes_total - total, @notes)
    put_notes(socket, work, work.notes, work[:next_cursor], want)
  end

  defp load_notes(socket, work),
    do:
      socket
      |> assign(draft: "", note_error: nil)
      |> put_notes(work, work.notes, work[:next_cursor], @notes)

  defp put_notes(socket, work, notes, cursor, want) do
    {older, cursor} = older_notes(socket, work.id, cursor, want - length(notes))
    assign(socket, notes: notes ++ older, notes_total: work.notes_total, notes_cursor: cursor)
  end

  # up to `missing` notes from the cursor on, and the cursor after them
  defp older_notes(_socket, _id, cursor, missing) when is_nil(cursor) or missing <= 0,
    do: {[], cursor}

  defp older_notes(socket, id, cursor, missing) do
    cmd = %{id: id, cursor: cursor, limit: min(missing, 100)}

    case Net.run(socket, :work_read, &Get.run/3, cmd) do
      {:ok, %{notes: notes} = work} ->
        {rest, next} = older_notes(socket, id, work[:next_cursor], missing - length(notes))
        {notes ++ rest, next}

      {:error, _} ->
        {[], cursor}
    end
  end

  # What each assignee did with the handoff of this work: only what the member took part in.
  defp handoffs(socket, id) do
    case Inbox.run(socket.assigns.deps, socket.assigns.member.id, %{limit: 50}) do
      {:ok, %{handoffs: handoffs}} ->
        for %{anchor: %{id: ^id}, to: to, pending: pending, status: status} <- handoffs,
            # a replaced one says nothing about whether the assignee took it (HO11)
            status != :superseded,
            into: %{},
            do: {to, pending}

      _ ->
        %{}
    end
  end

  defp writable?(socket), do: Net.can?(socket, :work_write) and not socket.assigns.read_only

  defp owner?(socket, work), do: work.area in socket.assigns.me.decides

  defp manager?(socket, work),
    do:
      writable?(socket) and
        (work.author == socket.assigns.member.id or socket.assigns.member.id in work.assignees or
           owner?(socket, work))

  defp assigner?(socket, work),
    do: writable?(socket) and (work.author == socket.assigns.member.id or owner?(socket, work))

  # ---------------------------------------------------------------- events

  # whatever the person does next, the notice that the work had changed is over
  # What a form sent is on the page. The events that write read the detail again when done; these only show
  # something else of it, so they read it, and the right with it, first. Typing shows nothing new.
  @only_show ~w(dialog dialog_close notes_older)
  defp again(event, _params, %{assigns: %{submitted: %{}, work: %{id: id}}} = socket)
       when event in @only_show do
    socket = load_detail(socket, id)
    if socket.assigns.work, do: {:cont, socket}, else: {:halt, socket}
  end

  defp again(_event, _params, socket), do: {:cont, socket}

  defp forget_moved(_event, _params, socket), do: {:cont, assign(socket, moved: false)}

  @impl true
  def handle_event("filter", %{"f" => params}, socket) do
    query = params |> Map.take(@filters) |> Map.reject(fn {_, v} -> v in [nil, ""] end)
    {:noreply, push_patch(socket, to: socket.assigns.base <> query_string(query))}
  end

  def handle_event("view", %{"vista" => vista}, socket) do
    query = Map.put(socket.assigns.filters, "vista", vista)
    {:noreply, push_patch(socket, to: socket.assigns.base <> query_string(query))}
  end

  def handle_event("note_typed", %{"note" => %{"text" => text}}, socket),
    do: {:noreply, assign(socket, draft: text, note_error: nil)}

  def handle_event("note_add", %{"note" => %{"text" => text}}, socket) do
    socket = assign(socket, draft: text)

    if String.trim(text) == "" do
      {:noreply, assign(socket, note_error: gettext("Write the note first."))}
    else
      cmd = %{id: socket.assigns.work.id, note: text}

      case Net.write(socket, :work_write, &AddNote.run/3, cmd) do
        {:ok, _} ->
          {:noreply, socket |> assign(draft: "", note_error: nil) |> load_detail(cmd.id)}

        {:error, error} ->
          {:noreply, assign(socket, note_error: Net.message(error))}
      end
    end
  end

  def handle_event("note_remove", %{"id" => note_id}, socket) do
    cmd = %{id: socket.assigns.work.id, note_id: note_id}

    case Net.write(socket, :work_write, &RemoveNote.run/3, cmd) do
      {:ok, _} ->
        {:noreply, socket |> assign(error: nil) |> load_detail(cmd.id)}

      {:error, error} ->
        {:noreply, assign(socket, error: Net.message(error))}
    end
  end

  def handle_event("notes_older", _params, socket) do
    %{work: work, notes: notes, notes_cursor: cursor} = socket.assigns
    {older, next} = older_notes(socket, work.id, cursor, @notes)
    {:noreply, socket |> assign(notes: notes ++ older, notes_cursor: next) |> name_systems(work)}
  end

  def handle_event("toggle", %{"id" => id}, socket),
    do: {:noreply, assign(socket, open: if(socket.assigns.open != id, do: id))}

  def handle_event("more", _params, socket),
    do: {:noreply, load_page(socket, socket.assigns.cursor)}

  def handle_event("new", _params, socket),
    do: {:noreply, assign(socket, creating: socket.assigns.can_write, created: nil, errors: %{})}

  def handle_event("new_cancel", _params, socket),
    do: {:noreply, assign(socket, creating: false, errors: %{}, form: blank_form())}

  def handle_event("create", %{"w" => form}, socket) do
    socket = assign(socket, form: form, errors: %{}, error: nil)

    with :ok <- required(form),
         {:ok, due} <- due(form["due"]) do
      create(socket, form, due)
    else
      {:error, errors} -> {:noreply, assign(socket, errors: errors)}
    end
  end

  # the confirmation of a start is not one of these: only the core asks for it
  def handle_event("dialog", %{"d" => d}, socket) when d in ~w(block assign close),
    do: {:noreply, assign(socket, dialog: String.to_existing_atom(d), confirm: nil, error: nil)}

  def handle_event("dialog", _params, socket), do: {:noreply, socket}

  def handle_event("dialog_close", _params, socket),
    do: {:noreply, assign(socket, dialog: nil, confirm: nil, error: nil)}

  # "Resume" says so; anything else that asks for `in_progress`, also forged, is "Start"
  def handle_event(
        "move",
        %{"to" => "in_progress", "as" => "resume"},
        %{assigns: %{work: %{}}} = socket
      ),
      do: start(socket, nil)

  def handle_event("move", %{"to" => "in_progress"}, %{assigns: %{work: %{}}} = socket),
    do: start_open(socket, nil)

  def handle_event("move", %{"to" => "open"}, %{assigns: %{work: %{}}} = socket),
    do: change(socket, %{state: :open}, gettext("Done."))

  def handle_event("move", _params, socket), do: {:noreply, socket}

  def handle_event("start_confirm", _params, %{assigns: %{work: %{}}} = socket),
    do: start_open(socket, socket.assigns.confirm)

  def handle_event("start_confirm", _params, socket), do: {:noreply, socket}

  def handle_event("block", %{"block" => %{"reason" => reason}}, socket),
    do: change(socket, %{state: :blocked, reason: String.trim(reason)}, gettext("Blocked."))

  def handle_event("assign", %{"assign" => %{"add" => add}}, socket) do
    ids = add |> String.split([",", " "], trim: true)
    change(socket, %{assign: ids}, gettext("Assigned."))
  end

  def handle_event("unassign", %{"id" => id}, socket),
    do: change(socket, %{unassign: [id]}, gettext("Removed."))

  def handle_event("close", %{"close" => form}, socket) do
    cmd =
      %{
        id: socket.assigns.work.id,
        outcome: String.to_existing_atom(form["outcome"]),
        reason: String.trim(form["reason"] || "")
      }
      |> put(:claim, claim(form))

    opts = %{decide: Net.can?(socket, :claim_decide)}
    close = &Close.run(&1, &2, &3, opts)
    cmd = put(cmd, :branch, form["branch"])

    case Net.write(socket, :work_write, close, cmd) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(dialog: nil, error: nil, info: gettext("Closed."))
         |> load_detail(cmd.id)}

      {:error, error} ->
        {:noreply, assign(socket, error: Net.message(error))}
    end
  end

  defp claim(%{"claim_text" => text} = form) when text not in [nil, ""],
    do: %{
      text: String.trim(text),
      source: %{location: String.trim(form["claim_source"] || ""), excerpt: String.trim(text)}
    }

  defp claim(_form), do: nil

  defp change(socket, changes, info) do
    case write_change(socket, changes, %{}) do
      {:ok, result} -> changed(assign(socket, done: false), result, info)
      {:error, error} -> {:noreply, assign(socket, error: Net.message(error))}
    end
  end

  # To start is for an open work: one that another started, blocked or closed meanwhile is left as it is
  # (resuming it is another button).
  defp start_open(%{assigns: %{work: %{id: id}}} = socket, seen) do
    case Net.run(socket, :work_read, &Get.run/3, %{id: id}) do
      {:ok, %{state: state}} when state != :open ->
        {:noreply,
         socket
         |> assign(dialog: nil, confirm: nil, error: nil, info: nil, moved: true)
         |> load_detail(id)}

      _ ->
        start(socket, seen)
    end
  end

  # `seen` is what the person was shown of what the work waits for, nil when nothing was
  defp start(socket, seen) do
    case write_change(socket, %{state: :in_progress}, %{confirm_waiting: seen}) do
      {:ok, result} ->
        changed(assign(socket, done: seen != nil), result, gettext("Done."))

      {:error, %{code: :work_waiting, details: %{waits_for: waits_for}}} ->
        {:noreply,
         socket
         |> assign(
           dialog: :start,
           confirm: waits_for,
           confirm_changed: seen != nil,
           error: nil,
           info: nil
         )
         |> load_detail(socket.assigns.work.id)}

      {:error, error} ->
        {:noreply, assign(socket, error: Net.message(error))}
    end
  end

  defp write_change(socket, changes, extra) do
    cmd = Map.put(changes, :id, socket.assigns.work.id)
    # leaving an approval phase by its blocked exit asks for `decide` (ADR-082)
    opts = Map.put(extra, :decide, Net.can?(socket, :claim_decide))
    Net.write(socket, :work_write, &Update.run(&1, &2, &3, opts), cmd)
  end

  defp changed(socket, result, info) do
    {:noreply,
     socket
     |> assign(
       dialog: nil,
       confirm: nil,
       error: nil,
       info: info <> failed_handoffs(result)
     )
     |> load_detail(socket.assigns.work.id)}
  end

  # ---------------------------------------------------------------- creating on the page (FT3)

  defp blank_form,
    do: %{
      "title" => "",
      "area" => "",
      "acceptance" => "",
      "assignee" => "",
      "priority" => "normal",
      "due" => ""
    }

  defp required(form) do
    errors =
      %{}
      |> put_error(
        "title",
        String.trim(form["title"] || "") == "",
        gettext("Write what has to be done.")
      )
      |> put_error("area", form["area"] in [nil, ""], gettext("Choose an area."))

    if errors == %{}, do: :ok, else: {:error, errors}
  end

  defp put_error(errors, key, true, text), do: Map.put(errors, key, text)
  defp put_error(errors, _key, false, _text), do: errors

  defp due(value) do
    case WorkView.parse_due(value) do
      :error -> {:error, %{"due" => gettext("The date is not valid.")}}
      at -> {:ok, at}
    end
  end

  defp create(socket, form, due) do
    cmd =
      %{
        area: form["area"],
        title: String.trim(form["title"]),
        priority: String.to_existing_atom(form["priority"]),
        assignees: if(form["assignee"] in [nil, ""], do: [], else: [form["assignee"]])
      }
      |> put(:acceptance, String.trim(form["acceptance"] || ""))
      |> put(:due_at, due)

    case Net.write(socket, :work_write, &Create.run/3, cmd) do
      {:ok, result} ->
        {:noreply,
         socket
         |> assign(
           creating: false,
           form: blank_form(),
           created: gettext("Work created.") <> relay(result)
         )
         |> load_list()}

      {:error, error} ->
        {:noreply, fail(socket, error, form)}
    end
  end

  # Whoever could be warned gets a handoff; whoever could not is named (WK6).
  defp relay(%{assigned: [_ | _]} = result) do
    case failed_handoffs(result) do
      "" -> " " <> gettext("Whoever is assigned receives a handoff.")
      failed -> failed
    end
  end

  defp relay(_result), do: ""

  # A refusal goes beside the field it is about.
  defp fail(socket, %{code: :forbidden_data} = error, form),
    do: assign(socket, errors: %{field_of(error, form) => Net.message(error)})

  defp fail(socket, %{code: :area_not_found} = error, _form),
    do: assign(socket, errors: %{"area" => Net.message(error)})

  defp fail(socket, %{code: :unknown_assignee} = error, _form),
    do: assign(socket, errors: %{"assignee" => Net.message(error)})

  defp fail(socket, error, _form), do: assign(socket, error: Net.message(error))

  # The message quotes what was refused: the field that holds it is the one to mark.
  defp field_of(%{message: message}, form) do
    with [_, match] <- Regex.run(~r/: "(.*)"\./, message || ""),
         field when not is_nil(field) <-
           Enum.find(~w(title acceptance), &String.contains?(form[&1] || "", match)) do
      field
    else
      _ -> "title"
    end
  end

  # The assignment stands even when the handoff could not be sent: say so (WK6).
  defp failed_handoffs(%{handoffs: handoffs}) do
    case for(%{to: to, status: {:failed, _}} <- handoffs, do: to) do
      [] ->
        ""

      to ->
        " " <>
          gettext("Could not notify %{names} (they cannot see the area).",
            names: Enum.join(to, ", ")
          )
    end
  end

  defp failed_handoffs(_), do: ""

  # The filters in words, each with the list without it (UX2).
  defp chips(base, filters) do
    for key <- ~w(q area estado quien prio), value = filters[key] do
      %{label: chip_label(key, value), path: base <> query_string(Map.delete(filters, key))}
    end
  end

  defp chip_label("q", words), do: gettext("“%{words}”", words: words)
  defp chip_label("area", area), do: area
  defp chip_label("estado", "todos"), do: gettext("All states")

  defp chip_label("estado", state),
    do: state |> states() |> hd() |> WorkView.state_label() |> String.capitalize()

  defp chip_label("quien", who),
    do: Enum.find_value(who(), who, fn {key, _, chip} -> key == who && chip end)

  defp chip_label("prio", priority),
    do:
      gettext("Priority %{priority}",
        priority: WorkView.priority_label(String.to_existing_atom(priority))
      )

  defp query_string(query) when map_size(query) == 0, do: ""
  defp query_string(query), do: "?" <> URI.encode_query(query)

  # ---------------------------------------------------------------- render

  @impl true
  def render(assigns), do: render_page(assigns)

  defp render_page(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:work} {net_assigns(assigns)}>
      <%= if @work do %>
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
      title={gettext("Work")}
      intro={
        gettext(
          "What has to be done, who carries it and where it stands. It is not knowledge: it does not come out when asking."
        )
      }
    >
      <:actions>
        <.link id="work-cases" navigate={~p"/n/#{@network}/cases"}>{gettext("Cases")}</.link>
        <Cajetin.button :if={@can_write && !@creating} id="work-new" phx-click="new">
          {gettext("+ New work")}
        </Cajetin.button>
      </:actions>
    </Cajetin.page_header>
    <Cajetin.notice :if={@error} kind={:error}>{@error}</Cajetin.notice>
    <div :if={@created} id="work-created">
      <Cajetin.notice kind={:ok}>✓ {@created}</Cajetin.notice>
    </div>
    <.new_form
      :if={@creating}
      form={@form}
      errors={@errors}
      areas={@areas}
      names={@names}
      me={@member.id}
    />
    <form id="work-filters" class="cj-list-filters" phx-change="filter" phx-submit="filter">
      <Cajetin.search_box
        id="f-q"
        name="f[q]"
        label={gettext("Search work by words")}
        value={@filters["q"]}
        placeholder={gettext("Words of the title or the description")}
      />
      <Cajetin.filter_bar>
        <div class="cj-field">
          <label for="f-area">{gettext("Area")}</label>
          <select id="f-area" name="f[area]">
            <option value="">{gettext("All areas")}</option>
            <option :for={a <- @areas} value={a} selected={@filters["area"] == a}>{a}</option>
          </select>
        </div>
        <div class="cj-field">
          <label for="f-estado">{gettext("State")}</label>
          <select id="f-estado" name="f[estado]">
            <option value="">{gettext("Open and in progress")}</option>
            <option value="todos" selected={@filters["estado"] == "todos"}>
              {gettext("All")}
            </option>
            <option
              :for={s <- WorkView.states()}
              value={s}
              selected={@filters["estado"] == to_string(s)}
            >
              {s |> WorkView.state_label() |> String.capitalize()}
            </option>
          </select>
        </div>
        <div class="cj-field">
          <label for="f-quien">{gettext("Whose")}</label>
          <select id="f-quien" name="f[quien]">
            <option value="">{gettext("Any")}</option>
            <option :for={{key, text, _} <- who()} value={key} selected={@filters["quien"] == key}>
              {text}
            </option>
          </select>
        </div>
        <div class="cj-field">
          <label for="f-prio">{gettext("Priority")}</label>
          <select id="f-prio" name="f[prio]">
            <option value="">{gettext("Any")}</option>
            <option
              :for={p <- ~w(urgent high normal low)a}
              value={p}
              selected={@filters["prio"] == to_string(p)}
            >
              {p |> WorkView.priority_label() |> String.capitalize()}
            </option>
          </select>
        </div>
      </Cajetin.filter_bar>
      <input type="hidden" name="f[vista]" value={@filters["vista"]} />
    </form>
    <div class="cj-row" role="group" aria-label={gettext("View")}>
      <button
        class="cj-w-seg"
        phx-click="view"
        phx-value-vista="lista"
        aria-pressed={to_string(@filters["vista"] != "tablero")}
      >
        {gettext("List")}
      </button>
      <button
        class="cj-w-seg"
        phx-click="view"
        phx-value-vista="tablero"
        aria-pressed={to_string(@filters["vista"] == "tablero")}
      >
        {gettext("Board")}
      </button>
    </div>
    <%= if @filters["vista"] == "tablero" do %>
      <div class="cj-w-board" id="work-board">
        <section
          :for={
            {key, title} <- [
              open: gettext("Open"),
              in_progress: gettext("In progress"),
              blocked: gettext("Blocked"),
              closed: gettext("Closed")
            ]
          }
          class="cj-card"
          data-column={key}
        >
          <h2 class="cj-w-colhead">{title} <span class="cj-w-chip">{@board[key].total}</span></h2>
          <.link
            :for={w <- @board[key].works}
            navigate={"#{@base}/#{w.id}"}
            class="cj-w-tile"
            data-work={w.id}
          >
            <span class="cj-w-id">{WorkView.short_id(w.id)}</span>
            <strong>{w.title}</strong>
            <span class="cj-w-sub">
              {Enum.join(w.assignees, ", ")}{w[:system] && w.system.name}
              <WorkView.state_mark :if={key == :closed} state={w.state} />
              <WorkView.waiting_mark :if={w.waiting} />
            </span>
          </.link>
        </section>
      </div>
    <% else %>
      <Cajetin.count_line
        id="work-count"
        text={count_text(@total)}
        chips={chips(@base, @filters)}
        clear_path={@base <> query_string(Map.take(@filters, ["vista"]))}
      >
        <:extra>
          <span :if={@overdue > 0} class="cj-mark cj-warn" id="work-overdue">
            {overdue_text(@overdue)}
          </span>
        </:extra>
      </Cajetin.count_line>
      <Cajetin.empty :if={@works == []}>
        {gettext("There is no work with those filters.")}
      </Cajetin.empty>
      <div :if={@works != []} class="cj-card" id="work-list">
        <div class="cj-w-head cj-label" aria-hidden="true">
          <span>{gettext("Id")}</span><span>{gettext("Work")}</span><span>{gettext("State")}</span><span>{gettext(
            "Assigned"
          )}</span><span>{gettext("Due")}</span>
        </div>
        <Cajetin.list_row :for={w <- @works} id={w.id} open={@open == w.id} data-work={w.id}>
          <:summary>
            <span class="cj-w-row">
              <span class="cj-w-id">{WorkView.short_id(w.id)}</span>
              <span>
                <strong class="cj-w-title">{w.title}</strong>
                <span class="cj-w-sub">
                  {w.area} · <WorkView.priority_mark priority={w.priority} />
                </span>
              </span>
              <span>
                <WorkView.state_mark state={w.state} />
                <WorkView.waiting_mark :if={w.waiting} />
              </span>
              <span>{assignees(w)}</span>
              <span><WorkView.due_mark work={w} now={@now} /></span>
            </span>
          </:summary>
          <div class="cj-strip">
            <Cajetin.strip_cell label={gettext("State")}>
              <WorkView.state_mark state={w.state} />
              <WorkView.waiting_mark :if={w.waiting} />
            </Cajetin.strip_cell>
            <Cajetin.strip_cell label={gettext("Area")}>{w.area}</Cajetin.strip_cell>
            <Cajetin.strip_cell label={gettext("Assigned")} grow={2}>
              {assignees(w)}
            </Cajetin.strip_cell>
            <Cajetin.strip_cell label={gettext("Due")}>
              <WorkView.due_mark work={w} now={@now} />
            </Cajetin.strip_cell>
            <Cajetin.strip_cell label={gettext("Priority")}>
              <WorkView.priority_mark priority={w.priority} />
            </Cajetin.strip_cell>
          </div>
          <div>
            <Cajetin.button navigate={"#{@base}/#{w.id}"}>{gettext("Open work →")}</Cajetin.button>
          </div>
        </Cajetin.list_row>
      </div>
      <Cajetin.more_button
        :if={@works != []}
        id="work-more"
        shown={length(@works)}
        total={@total}
        more={@cursor != nil}
      />
    <% end %>
    """
  end

  defp who do
    [
      {"yo", gettext("Assigned to me"), pgettext("work filter chip", "Assigned to me")},
      {"mios", gettext("Created by me"), pgettext("work filter chip", "Created by me")},
      {"nadie", gettext("Unassigned"), gettext("Unassigned")}
    ]
  end

  defp count_text(total),
    do: ngettext("%{shown} work", "%{shown} works", total, shown: Format.number(total))

  defp overdue_text(n),
    do: "! " <> ngettext("%{count} overdue", "%{count} overdue", n)

  defp new_form(assigns) do
    ~H"""
    <form id="work-new-form" class="cj-card cj-pad cj-w-form" phx-submit="create">
      <div class="cj-w-formrow">
        <Cajetin.field
          id="w-title"
          name="w[title]"
          label={gettext("What has to be done")}
          value={@form["title"]}
          error={@errors["title"]}
          maxlength="200"
          placeholder={gettext("Review the 2027 allowance table")}
        />
        <div class="cj-field">
          <label for="w-area">{gettext("Area")}</label>
          <select id="w-area" name="w[area]" aria-invalid={@errors["area"] && "true"}>
            <option value="">{gettext("Choose an area")}</option>
            <option :for={a <- @areas} value={a} selected={@form["area"] == a}>{a}</option>
          </select>
          <div :if={@errors["area"]} class="cj-notice cj-error" role="alert">! {@errors["area"]}</div>
        </div>
      </div>
      <div class="cj-w-formrow">
        <Cajetin.field
          id="w-acceptance"
          name="w[acceptance]"
          label={gettext("When it is done")}
          value={@form["acceptance"]}
          error={@errors["acceptance"]}
          placeholder={gettext("The table published as a claim of the area")}
        />
        <div class="cj-field">
          <label for="w-assignee">{gettext("Assign to")}</label>
          <select id="w-assignee" name="w[assignee]">
            <option value="">{gettext("Nobody yet")}</option>
            <option
              :for={{id, name} <- Enum.sort_by(@names, &elem(&1, 1))}
              value={id}
              selected={@form["assignee"] == id}
            >
              {if id == @me, do: gettext("Me (%{name})", name: name), else: name}
            </option>
          </select>
          <div :if={@errors["assignee"]} class="cj-notice cj-error" role="alert">
            ! {@errors["assignee"]}
          </div>
        </div>
        <div class="cj-field">
          <label for="w-priority">{gettext("Priority")}</label>
          <select id="w-priority" name="w[priority]">
            <option
              :for={p <- ~w(normal high urgent low)a}
              value={p}
              selected={@form["priority"] == to_string(p)}
            >
              {p |> WorkView.priority_label() |> String.capitalize()}
            </option>
          </select>
        </div>
        <Cajetin.field
          id="w-due"
          name="w[due]"
          type="date"
          label={gettext("Due")}
          value={@form["due"]}
          error={@errors["due"]}
        />
      </div>
      <p class="cj-hint">
        {gettext("Do not put passwords or personal data: the whole area sees the work.")}
      </p>
      <div class="cj-row">
        <Cajetin.button type="submit">{gettext("Create")}</Cajetin.button>
        <Cajetin.button type="button" quiet id="work-new-cancel" phx-click="new_cancel">
          {gettext("Cancel")}
        </Cajetin.button>
      </div>
    </form>
    """
  end

  defp notes(assigns) do
    assigns = assign(assigns, full: assigns.notes_total >= WorkNote.max_per_work())

    ~H"""
    <section class="cj-card" id="work-notes">
      <h2 class="cj-w-sec">
        {gettext("Notes")} <span class="cj-w-chip">{@notes_total}</span>
      </h2>
      <form
        :if={@manager and not @full}
        id="work-note-form"
        class="cj-pad cj-w-form"
        phx-submit="note_add"
        phx-change="note_typed"
      >
        <Cajetin.field
          id="work-note-text"
          name="note[text]"
          type="textarea"
          label={gettext("How it goes, for who takes it next")}
          value={@draft}
          error={@note_error}
          maxlength={WorkNote.max_text()}
          rows="3"
        />
        <div class="cj-row">
          <Cajetin.button type="submit">{gettext("Add note")}</Cajetin.button>
        </div>
      </form>
      <div :if={@manager and @full} class="cj-pad">
        {gettext("This work has all the notes it keeps.")}
      </div>
      <div :if={@notes == []} class="cj-pad">{gettext("No notes.")}</div>
      <div :for={n <- @notes} class="cj-w-note" data-note={n.id}>
        <div class="cj-w-sub">
          <strong>{Map.get(@systems, n.author, n.author)}</strong>
          <span :if={n[:agent]}>· {gettext("agent %{agent}", agent: n.agent)}</span>
          · {WorkView.date(n.at, true)}
        </div>
        <%= if n[:removed_at] do %>
          <div class="cj-w-sub">
            {gettext("Removed by %{name}", name: n.removed_by)} · {WorkView.date(n.removed_at, true)}
          </div>
        <% else %>
          <div class="cj-w-note-text" phx-no-format>{n.text}</div>
          <Cajetin.button
            :if={@writable and (n.author == @member.id or @owner)}
            class="cj-w-line"
            phx-click="note_remove"
            phx-value-id={n.id}
            data-confirm={gettext("Remove this note? Its text is deleted for good.")}
          >
            {gettext("Remove")}
          </Cajetin.button>
        <% end %>
      </div>
      <div :if={@notes_cursor} class="cj-w-note">
        <Cajetin.button id="work-notes-older" class="cj-w-line" phx-click="notes_older">
          {gettext("Show older")}
        </Cajetin.button>
      </div>
    </section>
    """
  end

  # the phase an external system does (ADR-143)
  defp assignees(%{assignees: [], system: system}), do: system.name
  defp assignees(%{assignees: []}), do: "—"
  defp assignees(%{assignees: ids}), do: Enum.join(ids, ", ")

  defp agent_name(work, actor_id),
    do: Enum.find_value(work.assignee_agents, &(&1.assignee == actor_id && &1.agent.name))

  defp detail(assigns) do
    w = assigns.work
    socket = %{assigns: assigns}

    assigns =
      assign(assigns,
        manager: manager?(socket, w) and w.state in WorkView.standing(),
        assigner: assigner?(socket, w) and w.state in WorkView.standing(),
        standing: w.state in WorkView.standing(),
        writable: writable?(socket),
        owner: owner?(socket, w),
        titles: Map.new(w.depends_on, &{&1.id, &1.title})
      )

    ~H"""
    <div class="cj-row">
      <.link navigate={@base}>← {gettext("Work")}</.link>
      <span class="cj-label">{WorkView.short_id(@work.id)} · {@work.area}</span>
    </div>
    <div :if={@info && !@done} id="work-info">
      <Cajetin.notice kind={:ok}>{@info}</Cajetin.notice>
    </div>
    <%!-- after a confirmation the button that opened it is gone: the focus goes to what was done --%>
    <div :if={@info && @done} id="work-done" tabindex="-1" phx-mounted={JS.focus()}>
      <Cajetin.notice kind={:ok}>{@info}</Cajetin.notice>
    </div>
    <div :if={@moved} id="work-moved" tabindex="-1" phx-mounted={JS.focus()}>
      <Cajetin.notice kind={:warn}>
        {gettext("The work changed while you were looking: check how it is now.")}
      </Cajetin.notice>
    </div>
    <Cajetin.notice :if={@error && @dialog == nil} kind={:error}>{@error}</Cajetin.notice>
    <TejenteWeb.Submitted.origin submitted={@submitted} />
    <article class="cj-card" id="work-detail">
      <h1 class="cj-statement">{@work.title}</h1>
      <div class="cj-strip">
        <Cajetin.strip_cell label={gettext("State")}>
          <WorkView.state_mark state={@work.state} />
          <WorkView.waiting_mark :if={@work.waiting} />
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Responsible")}>
          {cond do
            @work.assignees != [] -> Enum.join(@work.assignees, ", ")
            @work[:role] -> gettext("for %{role}", role: @work.role)
            @work[:system] -> @work.system.name
            true -> gettext("unassigned")
          end}
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Priority")}>
          <WorkView.priority_mark priority={@work.priority} />
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Due")}>
          <WorkView.due_mark work={@work} now={@now} />
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Author and area")}>
          {Map.get(@systems, @work.author, @work.author)} · {@work.area}
        </Cajetin.strip_cell>
      </div>
    </article>
    <TejenteWeb.Submitted.section submitted={@submitted} network={@network} />
    <div class="cj-row" id="work-actions">
      <Cajetin.button
        :if={@manager and @work.state == :open}
        id="work-start"
        phx-click="move"
        phx-value-to="in_progress"
        phx-value-as="start"
      >
        ▶ {gettext("Start")}
      </Cajetin.button>
      <Cajetin.button
        :if={@manager and @work.state == :blocked}
        id="work-resume"
        phx-click="move"
        phx-value-to="in_progress"
        phx-value-as="resume"
      >
        ▶ {gettext("Resume")}
      </Cajetin.button>
      <Cajetin.button
        :if={@manager and @work.state == :in_progress}
        class="cj-w-line"
        phx-click="dialog"
        phx-value-d="block"
      >
        ! {gettext("Block…")}
      </Cajetin.button>
      <Cajetin.button
        :if={@manager and @work.state == :in_progress}
        class="cj-w-line"
        phx-click="move"
        phx-value-to="open"
      >
        {gettext("Return to open")}
      </Cajetin.button>
      <Cajetin.button :if={@assigner} class="cj-w-line" phx-click="dialog" phx-value-d="assign">{gettext(
        "Reassign…"
      )}</Cajetin.button>
      <Cajetin.button :if={@manager} class="cj-w-line" navigate={"#{@base}/#{@work.id}/edit"}>{gettext(
        "Edit"
      )}</Cajetin.button>
      <Cajetin.button :if={@manager} danger phx-click="dialog" phx-value-d="close">{gettext("Close…")}</Cajetin.button>
    </div>
    <div class="cj-w-cols">
      <div class="cj-w-stack">
        {waits(assigns)}
        <section class="cj-card">
          <h2 class="cj-w-sec">{gettext("Description")}</h2>
          <div class="cj-pad">{@work.description || gettext("No description.")}</div>
          <h2 class="cj-w-sec">{gettext("Acceptance criterion")}</h2>
          <div class="cj-pad">{@work.acceptance || gettext("No criterion.")}</div>
        </section>
        {notes(assigns)}
        <section class="cj-card" id="work-links">
          <h2 class="cj-w-sec">{gettext("Links")}</h2>
          <div :if={@work.links == []} class="cj-pad">{gettext("No links.")}</div>
          <div :for={l <- @work.links} class="cj-w-link">
            <span class="cj-mark cj-expired">{WorkView.link_word(l)}</span>
            <%= if path = WorkView.link_path(@network, l) do %>
              <.link navigate={path}>{l.id}</.link>
            <% else %>
              <span>{l.id}</span>
            <% end %>
          </div>
        </section>
        <section class="cj-card" id="work-history">
          <h2 class="cj-w-sec">{gettext("History")}</h2>
          <ul class="cj-w-tl">
            <li :for={h <- Enum.reverse(@work.history)}>
              <strong>{WorkView.entry_text(h, @titles)}</strong>
              {gettext("by %{name}", name: Map.get(@systems, h.by, h.by))} · {WorkView.date(
                h.at,
                true
              )}
              <span :if={h.reason} class="cj-w-sub">{gettext("“%{text}”", text: h.reason)}</span>
            </li>
          </ul>
        </section>
      </div>
      <div class="cj-w-stack">
        <section class="cj-card" id="work-assignees">
          <h2 class="cj-w-sec">{gettext("Assignees")}</h2>
          <div :if={@work.assignees == [] and !@work[:system]} class="cj-pad">
            {gettext("Nobody yet.")}
          </div>
          <div :if={@work[:system]} class="cj-pad" data-system>{@work.system.name}</div>
          <div :if={@work.claim} id="work-claim" class="cj-pad">
            {gettext("Held by agent %{agent} (%{name}) until %{until}",
              agent: @work.claim.agent,
              name: @work.claim.by,
              until: WorkView.date(@work.claim.expires_at, true)
            )}
          </div>
          <div :for={a <- @work.assignees} class="cj-w-who" data-assignee={a}>
            <strong>{a}</strong>
            <span :if={agent_name(@work, a)} class="cj-w-sub" data-agent>
              {gettext("agent %{agent}", agent: agent_name(@work, a))}
            </span>
            <span :if={Map.get(@handoffs, a) == false} class="cj-mark cj-warn">! {gettext(
              "not acknowledged"
            )}</span>
            <span :if={Map.get(@handoffs, a) == true} class="cj-mark cj-active">✓ {gettext(
              "acknowledged"
            )}</span>
            <button :if={@assigner} class="cj-btn cj-btn-quiet" phx-click="unassign" phx-value-id={a}>
              {gettext("Remove")}
            </button>
          </div>
        </section>
        <Cajetin.notice kind={:info}>
          {gettext(
            "When assigning, each new person or agent receives a handoff anchored to this work. On acknowledging it, the work moves to “in progress” by itself."
          )}
        </Cajetin.notice>
        <section :if={@work.result} class="cj-card" id="work-result">
          <h2 class="cj-w-sec">{gettext("Result")}</h2>
          <div class="cj-pad">
            <.link
              :if={@work.result[:claim_id]}
              navigate={"/n/#{@network}/claims/#{@work.result.claim_id}"}
            >
              {gettext("Claim it leaves: %{id}", id: @work.result.claim_id)}
            </.link>
          </div>
        </section>
      </div>
    </div>
    {dialogs(assigns)}
    """
  end

  # What it waits for and what depends on it; a section with nothing to show does not appear.
  defp waits(assigns) do
    %{work: work, standing: standing} = assigns
    ended = Enum.filter(work.depends_on, &(&1.state in [:rejected, :obsolete]))

    assigns =
      assign(assigns,
        hidden: Map.get(work, :waiting_on_hidden, false),
        ended: if(standing, do: ended, else: [])
      )

    ~H"""
    <section :if={@work.depends_on != [] or @hidden} class="cj-card" id="work-waits">
      <h2 class="cj-w-sec">{gettext("Waits for")}</h2>
      <.dependency :for={d <- @work.depends_on} base={@base} dep={d} />
      <div :if={@hidden} class="cj-w-link">{gettext("Something you cannot see")}</div>
      <div :if={@ended != []} id="work-stuck" class="cj-pad">
        <Cajetin.notice kind={:warn}>
          ! {gettext("Works that will not be done: %{titles}. Somebody has to decide.",
            titles: Enum.map_join(@ended, ", ", &gettext("“%{text}”", text: &1.title))
          )}
          {gettext("To take it off or change it, ask your agent.")}
        </Cajetin.notice>
      </div>
    </section>
    <section :if={@work.dependents != []} class="cj-card" id="work-dependents">
      <h2 class="cj-w-sec">{gettext("Works that depend on it")}</h2>
      <.dependency :for={d <- @work.dependents} base={@base} dep={d} />
      <div :if={@work[:dependents_more]} class="cj-w-link">{gettext("There are more.")}</div>
    </section>
    """
  end

  attr :base, :string, required: true
  attr :dep, :map, required: true

  defp dependency(assigns) do
    ~H"""
    <div class="cj-w-link" data-dep={@dep.id}>
      <WorkView.state_mark state={@dep.state} />
      <.link class="cj-w-dep" navigate={"#{@base}/#{@dep.id}"}>{@dep.title}</.link>
    </div>
    """
  end

  # what the person is asked to confirm: as the core said it, not as the page is now
  defp start_dialog(assigns) do
    ~H"""
    <.focus_wrap id="work-start-wrap" class="cj-pad cj-w-form">
      <h2 id="dlg-title">{gettext("Start a work that waits?")}</h2>
      <div :if={@confirm_changed} id="work-start-changed">
        <Cajetin.notice kind={:warn}>
          {gettext("What it waits for changed since you were asked. Look again.")}
        </Cajetin.notice>
      </div>
      <Cajetin.notice :if={@error} kind={:error}>{@error}</Cajetin.notice>
      <p>{gettext("It still waits for:")}</p>
      <ul class="cj-plain cj-w-dialog-list">
        <li :for={d <- @confirm.works} class="cj-w-link">
          <WorkView.state_mark state={d.state} />
          <span class="cj-w-dep">{d.title}</span>
        </li>
        <li :if={@confirm.hidden} class="cj-w-link">{gettext("Something you cannot see")}</li>
      </ul>
      <div class="cj-row">
        <Cajetin.button type="button" id="work-start-confirm" phx-click="start_confirm">
          ▶ {gettext("Start anyway")}
        </Cajetin.button>
        <Cajetin.button
          type="button"
          quiet
          id="work-start-cancel"
          phx-click="dialog_close"
          phx-mounted={JS.focus()}
        >
          {gettext("Cancel")}
        </Cajetin.button>
      </div>
    </.focus_wrap>
    """
  end

  defp dialogs(assigns) do
    ~H"""
    <div
      :if={@dialog}
      class="cj-w-dialog-wrap"
      id="work-dialog"
      phx-window-keydown="dialog_close"
      phx-key="Escape"
      phx-remove={@dialog == :start && JS.focus(to: "#work-start")}
    >
      <div class="cj-card cj-w-dialog" role="dialog" aria-modal="true" aria-labelledby="dlg-title">
        <%= case @dialog do %>
          <% :start -> %>
            {start_dialog(assigns)}
          <% :block -> %>
            <form phx-submit="block" class="cj-pad cj-w-form">
              <h2 id="dlg-title">{gettext("Block the work")}</h2>
              <Cajetin.notice :if={@error} kind={:error}>{@error}</Cajetin.notice>
              <Cajetin.field
                id="block-reason"
                name="block[reason]"
                type="textarea"
                label={gettext("Reason (required)")}
                value=""
                required
              />
              <div class="cj-row">
                <Cajetin.button type="submit">! {gettext("Block")}</Cajetin.button>
                <Cajetin.button type="button" quiet phx-click="dialog_close">
                  {gettext("Cancel")}
                </Cajetin.button>
              </div>
            </form>
          <% :assign -> %>
            <form phx-submit="assign" class="cj-pad cj-w-form">
              <h2 id="dlg-title">{gettext("Assign to")}</h2>
              <Cajetin.notice :if={@error} kind={:error}>{@error}</Cajetin.notice>
              <Cajetin.field
                id="assign-add"
                name="assign[add]"
                label={gettext("People or agents (ids, separated by commas)")}
                value=""
                required
              />
              <p class="cj-hint">
                {gettext("Each new assignee receives a handoff anchored to the work.")}
              </p>
              <div class="cj-row">
                <Cajetin.button type="submit">{gettext("Assign")}</Cajetin.button>
                <Cajetin.button type="button" quiet phx-click="dialog_close">
                  {gettext("Cancel")}
                </Cajetin.button>
              </div>
            </form>
          <% :close -> %>
            <form phx-submit="close" class="cj-pad cj-w-form" id="close-form">
              <h2 id="dlg-title">{gettext("Close the work")}</h2>
              <Cajetin.notice :if={@error} kind={:error}>{@error}</Cajetin.notice>
              <fieldset class="cj-choice-group">
                <legend>{gettext("How it ends")}</legend>
                <label
                  :for={
                    {o, text} <- [
                      done: pgettext("work outcome", "Done"),
                      rejected: pgettext("work outcome", "Rejected"),
                      obsolete: pgettext("work outcome", "Obsolete")
                    ]
                  }
                  class="cj-choice"
                >
                  <input type="radio" name="close[outcome]" value={o} checked={o == :done} /> {text}
                </label>
              </fieldset>
              <fieldset
                :if={@work[:case] && @work.case.branches != []}
                class="cj-choice-group"
                id="close-branch"
              >
                <legend>{gettext("Answer of the phase (only if it is done)")}</legend>
                <label
                  :for={{b, text} <- [yes: gettext("Yes"), no: gettext("No")]}
                  class="cj-choice"
                >
                  <input type="radio" name="close[branch]" value={b} /> {text}
                </label>
              </fieldset>
              <Cajetin.field
                id="close-reason"
                name="close[reason]"
                type="textarea"
                label={gettext("Reason or result (required)")}
                value=""
                required
              />
              <details>
                <summary>{gettext("Leave a claim as the result (only if it is done)")}</summary>
                <Cajetin.field
                  id="close-claim"
                  name="close[claim_text]"
                  type="textarea"
                  label={gettext("Claim")}
                  value=""
                />
                <Cajetin.field
                  id="close-source"
                  name="close[claim_source]"
                  label={gettext("Source (where it is recorded)")}
                  value=""
                />
                <p class="cj-hint">
                  {gettext(
                    "It is proposed in the area of the work: its policy decides whether it is published or waits for the owner."
                  )}
                </p>
              </details>
              <div class="cj-row">
                <Cajetin.button type="submit" danger>{gettext("Close")}</Cajetin.button>
                <Cajetin.button type="button" quiet phx-click="dialog_close">
                  {gettext("Cancel")}
                </Cajetin.button>
              </div>
            </form>
        <% end %>
      </div>
    </div>
    """
  end
end
