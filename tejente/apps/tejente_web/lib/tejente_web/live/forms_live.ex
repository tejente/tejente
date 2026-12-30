defmodule TejenteWeb.FormsLive do
  @moduledoc """
  The forms page (FM29), `/n/:network/forms`. For every member, the forms they can fill in. For who decides
  in an area, its forms, and with `?form=<id>` one of them: its address, settings and bag, with filters by
  state, date and origin, and mark as done, spam, delete, pause and resume. Every button and every event is
  checked again by its use case, with the configuration of the network as it is then. Creating and editing
  forms is the agent's.

  Its open links (FM73) are made and revoked here. The address of a new one is shown once, held as
  `TejenteWeb.Typed`, and gone on the next patch or when the form can no longer be read. The bag filters by
  link, and lists what came by one, between two dates, before marking it as spam (FM72).

  What people sent is shown as text and only as text (FM30).
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Forms.Application.{
    Desk,
    LinkCreate,
    LinkRevoke,
    LinkUpdate,
    Mark,
    Overview,
    Pause,
    Publish,
    Spam,
    Submissions
  }

  alias TejenteWeb.{Cajetin, Directory, Format, FormInput, FormLinks, Net, NetScope, OpenLink}
  alias TejenteWeb.{Submitted, Typed}

  @page 20
  @filters ~w(form state origin link from to)
  @states ~w(received processed spam deleted)
  @origins ~w(agent web link)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Forms"),
       filters: %{},
       open: nil,
       confirm: nil,
       picked: [],
       preview: nil,
       preview_more: false,
       new_link: nil,
       link_request: Net.request_id(),
       info: nil,
       error: nil,
       read?: false
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters =
      for {key, value} <- Map.take(params, @filters),
          is_binary(value) and value != "",
          into: %{},
          do: {key, value}

    socket =
      assign(socket,
        filters: filters,
        open: nil,
        confirm: nil,
        picked: [],
        preview: nil,
        preview_more: false,
        new_link: nil,
        error: nil
      )

    # the first read of a page follows the one of its `mount`; any later one reads the member again
    if connected?(socket) and socket.assigns.read?,
      do: acting(socket, &load(&1, @page)),
      else: {:noreply, load(socket, @page)}
  end

  defp load(socket, want) do
    overview =
      case Net.run(socket, :work_read, &Overview.run/3) do
        {:ok, overview} -> overview
        {:error, _} -> %{fill: [], managed: []}
      end

    socket
    |> assign(fill: overview.fill, managed: overview.managed, read?: true)
    |> load_desk(socket.assigns.filters["form"], want)
  end

  defp load_desk(socket, nil, _want), do: no_desk(socket, false)

  defp load_desk(socket, id, want) do
    with {:ok, desk} <- Net.run(socket, :work_read, &Desk.run/3, %{id: id}),
         {:ok, bag} <- bag(socket, command(id, socket.assigns.filters, desk.links), want) do
      assign(socket,
        desk: desk,
        missing: false,
        sent: Enum.map(bag.submissions, &unprinted/1),
        names: Directory.names(socket.assigns.current_actor, socket.assigns.network),
        versions: bag.versions,
        opening: bag.opening,
        more: bag.more
      )
    else
      {:error, _} -> no_desk(socket, true)
    end
  end

  # nothing of a form stays on the page, nor in the socket, once it cannot be read
  defp no_desk(socket, missing),
    do:
      assign(socket,
        desk: nil,
        missing: missing,
        sent: [],
        names: %{},
        versions: %{},
        opening: MapSet.new(),
        picked: [],
        preview: nil,
        preview_more: false,
        new_link: nil,
        more: false
      )

  # what people sent is printed by no crash report of this page (FM32)
  defp unprinted(%{data: data} = sent) when is_map(data),
    do: %{sent | data: %Typed{values: data}}

  defp unprinted(sent), do: sent

  # the pages are read again from the first up to the number shown, so nothing is repeated or lost
  defp bag(socket, cmd, want, shown \\ [], versions \\ %{}, opening \\ MapSet.new()) do
    with {:ok, page} <- Net.run(socket, :work_read, &Submissions.run/3, cmd) do
      shown = shown ++ page.submissions
      versions = Enum.into(page.versions, versions, &{&1.number, &1.fields})
      opening = for v <- page.versions, v[:opens_case], into: opening, do: v.number

      if page[:next_cursor] && length(shown) < want,
        do: bag(socket, Map.put(cmd, :cursor, page.next_cursor), want, shown, versions, opening),
        else:
          {:ok,
           %{
             submissions: shown,
             versions: versions,
             opening: opening,
             more: page[:next_cursor] != nil
           }}
    end
  end

  # a link of the address that the form does not have filters nothing
  defp command(id, filters, links) do
    %{
      id: id,
      limit: @page,
      states: states(filters["state"]),
      origin: if(filters["origin"] in @origins, do: filters["origin"]),
      link: link_of(filters, links),
      since: moment_of(filters["from"], ~T[00:00:00]),
      until: moment_of(filters["to"], ~T[23:59:59.999999])
    }
  end

  defp link_of(filters, links),
    do: Enum.find_value(links, &if(&1.id == filters["link"], do: &1.id))

  defp states(state) when state in @states, do: [String.to_existing_atom(state)]
  defp states(_state), do: nil

  defp moment_of(day, time) do
    case Date.from_iso8601(day || "") do
      {:ok, date} -> DateTime.new!(date, time, "Etc/UTC")
      _ -> nil
    end
  end

  # ---------------------------------------------------------------- events

  @impl true
  def handle_event("filter", %{"f" => params}, socket) do
    query = Map.reject(params, fn {key, v} -> key not in @filters or v in [nil, ""] end)

    {:noreply,
     push_patch(socket,
       to: here(socket.assigns.network, Map.put(query, "form", socket.assigns.filters["form"]))
     )}
  end

  # opening one shows what was sent, so it is read again too
  def handle_event("toggle", %{"id" => id}, socket) do
    open = if socket.assigns.open != id, do: id

    acting(socket, fn socket ->
      socket
      |> assign(open: open, confirm: nil, info: nil, error: nil)
      |> load(max(length(socket.assigns.sent), @page))
    end)
  end

  def handle_event("more", _params, socket),
    do: acting(socket, &load(&1, length(&1.assigns.sent) + @page))

  def handle_event("ask", %{"act" => act, "id" => id}, socket)
      when act in ~w(spam delete link_revoke),
      do: {:noreply, assign(socket, confirm: {act, id}, info: nil, error: nil)}

  def handle_event("cancel", _params, %{assigns: %{confirm: {act, id}}} = socket) do
    {:noreply, socket |> assign(confirm: nil) |> push_event("focus", %{id: "#{act}-#{id}"})}
  end

  def handle_event("mark", %{"act" => act, "id" => id}, socket)
      when act in ~w(process spam delete) do
    cmd = %{id: id, mark: String.to_existing_atom(act)}

    acting(socket, fn socket ->
      write(socket, &Mark.run/3, cmd, &marked(act, &1))
    end)
  end

  # several as spam: ticked, listed with what will happen to each, and only then done (FM52)
  def handle_event("pick", %{"id" => id}, socket) do
    picked =
      if id in socket.assigns.picked,
        do: List.delete(socket.assigns.picked, id),
        else: socket.assigns.picked ++ [id]

    {:noreply, assign(socket, picked: picked, preview: nil, info: nil, error: nil)}
  end

  def handle_event("spam_list", _params, %{assigns: %{picked: [_ | _] = ids}} = socket) do
    acting(socket, fn socket ->
      socket = load(socket, max(length(socket.assigns.sent), @page))

      case Net.write(socket, :work_write, &Spam.run/3, %{ids: ids}) do
        {:ok, %{submissions: listed}} -> assign(socket, preview: listed, confirm: nil)
        {:error, error} -> assign(socket, preview: nil, error: Net.message(error))
      end
    end)
  end

  # what came by one link, between the two dates of the filters: listed, then marked by its ids (FM72)
  def handle_event("spam_link", _params, %{assigns: %{desk: %{}}} = socket) do
    acting(socket, fn socket ->
      socket = load(socket, max(length(socket.assigns.sent), 100))
      filters = socket.assigns.filters
      link = socket.assigns.desk && link_of(filters, socket.assigns.desk.links)

      if link, do: list_link(socket, link, filters), else: socket
    end)
  end

  def handle_event("spam_none", _params, socket),
    do: {:noreply, assign(socket, preview: nil, preview_more: false)}

  # what was listed is what is marked, whatever is ticked by now
  def handle_event("spam_all", _params, %{assigns: %{preview: [_ | _] = listed}} = socket) do
    cmd = %{ids: Enum.map(listed, & &1.submission_id), confirm: true}

    acting(socket, fn socket ->
      socket
      |> assign(picked: [], preview: nil, preview_more: false)
      |> write(&Spam.run/3, cmd, &spammed/1)
    end)
  end

  def handle_event("pause", _params, %{assigns: %{desk: %{id: id}}} = socket),
    do:
      acting(socket, fn socket -> write(socket, &Pause.run/3, %{id: id}, fn _ -> paused() end) end)

  def handle_event("resume", _params, %{assigns: %{desk: %{id: id}}} = socket) do
    cmd = %{id: id, resume: true}
    acting(socket, fn socket -> write(socket, &Publish.run/3, cmd, fn _ -> resumed() end) end)
  end

  def handle_event(
        "link_create",
        %{"link" => %{"name" => name} = link, "request" => "web-" <> rest = nonce},
        %{assigns: %{desk: %{}}} = socket
      )
      when is_binary(name) and byte_size(rest) <= 40,
      do: acting(socket, &create_link(&1, link, nonce))

  def handle_event("link_revoke", %{"id" => id}, socket) do
    acting(socket, fn socket ->
      write(socket, &LinkRevoke.run/3, %{id: id}, fn _ ->
        gettext("The link is revoked: it takes nothing more.")
      end)
    end)
  end

  def handle_event("link_update", %{"link" => id, "limit" => limit, "request" => nonce}, socket)
      when is_binary(nonce) and byte_size(nonce) <= 40,
      do: acting(socket, &update_link(&1, id, limit, nonce))

  def handle_event("link_done", _params, socket),
    do: {:noreply, assign(socket, new_link: nil)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # who the member is and what the network lets them do are read again before anything happens
  defp acting(socket, act) do
    case NetScope.reload(socket) do
      {:ok, socket} -> {:noreply, act.(socket)}
      {:gone, socket} -> {:noreply, socket}
    end
  end

  defp write(socket, use_case, cmd, done) do
    {info, error} =
      case Net.write(socket, :work_write, use_case, cmd) do
        {:ok, result} -> {done.(result), nil}
        {:error, %{code: :draft_waiting}} -> {nil, draft_text()}
        {:error, error} -> {nil, Net.message(error)}
      end

    socket
    |> assign(info: info, error: error, confirm: nil)
    |> load(max(length(socket.assigns.sent), @page))
    # the button that was used is gone: the focus goes to what was done
    |> push_event("focus", %{id: "forms-done"})
  end

  defp create_link(%{assigns: %{desk: nil}} = socket, _link, _nonce), do: socket

  defp create_link(socket, link, nonce) do
    cmd = %{
      request_id: "#{socket.assigns.member.id}:web:#{nonce}",
      id: socket.assigns.desk.id,
      name: link["name"],
      ends_at: moment_of(link["ends"], ~T[23:59:59]),
      daily_limit: whole(link["limit"])
    }

    case Net.write(socket, :work_write, &LinkCreate.run/3, cmd) do
      {:ok, %{token: token}} ->
        address = %Typed{values: %{address: OpenLink.address(socket.assigns.network, token.())}}

        socket
        |> assign(info: nil, error: nil, link_request: Net.request_id())
        |> load(max(length(socket.assigns.sent), @page))
        |> assign(new_link: address)
        |> push_event("focus", %{id: "new-link"})

      {:ok, _shown_before} ->
        told(
          socket,
          gettext("That link was already made, and its address is shown only once."),
          nil
        )

      {:error, error} ->
        told(socket, nil, link_error(error))
    end
  end

  defp update_link(socket, id, limit, nonce) do
    cmd = %{
      request_id: "#{socket.assigns.member.id}:web:#{nonce}",
      id: id,
      daily_limit: whole(limit)
    }

    case Net.write(socket, :work_write, &LinkUpdate.run/3, cmd) do
      {:ok, _} ->
        told(socket, gettext("The daily limit of the link is changed."), nil)

      {:error, %{code: :invalid_input}} ->
        told(socket, nil, gettext("A daily limit goes from 1 to 1,000."))

      {:error, error} ->
        told(socket, nil, Net.message(error))
    end
  end

  defp told(socket, info, error) do
    socket
    |> assign(info: info, error: error, link_request: Net.request_id())
    |> load(max(length(socket.assigns.sent), @page))
    |> push_event("focus", %{id: "forms-done"})
  end

  defp whole(text) when text in [nil, ""], do: nil

  defp whole(text) do
    case Integer.parse(to_string(text)) do
      {number, ""} -> number
      _ -> 0
    end
  end

  defp link_error(%{code: :limit_reached}),
    do: gettext("It has 10 open links: revoke one first.")

  defp link_error(%{code: :form_not_open}),
    do: gettext("Only a published form gets an open link.")

  defp link_error(%{code: :invalid_input}),
    do:
      gettext(
        "A name of up to 100 characters, an end that has not passed and a limit from 1 to 1,000."
      )

  defp link_error(error), do: Net.message(error)

  defp list_link(socket, link, filters) do
    cmd = %{
      link: link,
      since: moment_of(filters["from"], ~T[00:00:00]),
      until: moment_of(filters["to"], ~T[23:59:59.999999])
    }

    case Net.write(socket, :work_write, &Spam.run/3, cmd) do
      {:ok, %{submissions: []}} ->
        assign(socket, preview: nil, info: gettext("There is nothing to mark."), error: nil)

      {:ok, %{submissions: listed} = result} ->
        assign(socket,
          preview: listed,
          preview_more: result[:more] == true,
          confirm: nil,
          info: nil,
          error: nil
        )

      {:error, error} ->
        assign(socket, preview: nil, error: Net.message(error))
    end
  end

  defp marked("process", %{case_id: _}), do: gettext("Its case was opened.")
  defp marked("process", _result), do: gettext("Marked as done.")

  defp marked("spam", %{case: :cancelled}),
    do: gettext("Marked as spam. Its case was cancelled.")

  defp marked("spam", %{case: :left}),
    do: gettext("Marked as spam. Its case was left: somebody had started or changed it.")

  defp marked("spam", _result), do: gettext("Marked as spam.")
  defp marked("delete", _result), do: gettext("Its data was deleted.")

  defp spammed(%{submissions: done}) do
    gettext("Marked as spam: %{count}. Cases cancelled: %{cancelled}. Cases left: %{left}.",
      count: length(done),
      cancelled: Enum.count(done, &(&1.case == :cancelled)),
      left: Enum.count(done, &(&1.case == :left))
    )
  end

  defp becomes(:cancel), do: gettext("its case will be cancelled")

  defp becomes(:left),
    do: gettext("its case stays: somebody has started or changed it, or it ended")

  defp becomes(:none), do: gettext("it opened no case")

  # when and who, as the row of the bag says it
  defp said(sent, names, id) do
    case Enum.find(sent, &(&1.id == id)) do
      nil -> id
      s -> "#{moment(s.submitted_at)} · #{sender(s, names)}"
    end
  end

  defp paused, do: gettext("The form is paused: it takes nothing.")
  defp resumed, do: gettext("The form takes submissions again.")

  defp draft_text,
    do:
      gettext("It has a draft that is not published: your agent publishes it, which resumes it.")

  @impl true
  def handle_info({kind, _}, socket) when kind in [:network_changed, :domain_event],
    do: acting(socket, &load(&1, max(length(&1.assigns.sent), @page)))

  def handle_info(_message, socket), do: {:noreply, socket}

  # ---------------------------------------------------------------- addresses and words

  defp here(network, query) do
    case Map.reject(query, fn {_, v} -> v in [nil, ""] end) do
      empty when empty == %{} -> "/n/#{network}/forms"
      query -> "/n/#{network}/forms?" <> URI.encode_query(query)
    end
  end

  defp address(network, id), do: url(~p"/n/#{network}/forms/#{id}")

  defp state_mark(:published), do: {"✓", pgettext("form state", "published"), "cj-active"}
  defp state_mark(:paused), do: {"!", pgettext("form state", "paused"), "cj-warn"}
  defp state_mark(:draft), do: {"○", pgettext("form state", "draft"), "cj-todo"}
  defp state_mark(:archived), do: {"–", pgettext("form state", "archived"), "cj-expired"}
  defp state_mark(:received), do: {"○", pgettext("submission state", "waiting"), "cj-todo"}
  defp state_mark(:processed), do: {"✓", pgettext("submission state", "done"), "cj-active"}
  defp state_mark(:spam), do: {"!", pgettext("submission state", "spam"), "cj-warn"}
  defp state_mark(:deleted), do: {"–", pgettext("submission state", "deleted"), "cj-expired"}

  defp visibility(:inherit), do: gettext("Listed as its area is")
  defp visibility(:listed), do: gettext("Listed to every member")

  defp visibility(:hidden) do
    gettext(
      "Listed only to who writes in its area; where every person writes, to who decides there and who created it"
    )
  end

  defp origin(:agent), do: gettext("By an agent")
  defp origin(:web), do: gettext("By the web")
  defp origin(:link), do: gettext("By an open link")

  defp sender(%{link_name: link}, _names) when is_binary(link),
    do: Submitted.origin_text(link)

  defp sender(sent, names) do
    id = sent[:submitted_by]
    Map.get(names, id, id || "—")
  end

  defp moment(at), do: Format.datetime(at) <> " UTC"

  # ---------------------------------------------------------------- render

  attr :state, :atom, required: true

  defp mark(assigns) do
    {symbol, word, kind} = state_mark(assigns.state)
    assigns = assign(assigns, symbol: symbol, word: word, kind: kind)

    ~H"""
    <span class={["cj-mark px-2 py-0.5 text-xs", @kind]} data-state={@state}>{@symbol} {@word}</span>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:forms} {net_assigns(assigns)}>
      <div class="cj-forms">
        <div :if={@info || @error} id="forms-done" tabindex="-1">
          <Cajetin.notice :if={@info} id="forms-info" kind={:ok}>✓ {@info}</Cajetin.notice>
          <Cajetin.notice :if={@error} id="forms-error" kind={:error}>! {@error}</Cajetin.notice>
        </div>
        <.index
          :if={!@filters["form"]}
          fill={@fill}
          managed={@managed}
          network={@network}
        />
        <.link :if={@filters["form"]} patch={here(@network, %{})}>← {gettext("Forms")}</.link>
        <Cajetin.page_header :if={@missing} title={gettext("Forms")} />
        <Cajetin.empty :if={@missing}>
          <p id="forms-missing">{gettext("There is no such form for you to manage.")}</p>
        </Cajetin.empty>
        <.desk :if={@desk} {assigns} />
      </div>
    </Layouts.net>
    """
  end

  defp index(assigns) do
    ~H"""
    <Cajetin.page_header
      title={gettext("Forms")}
      intro={gettext("Send something to an area, and see what was sent to yours.")}
    />
    <Cajetin.empty :if={@fill == [] and @managed == []}>
      <p>{gettext("There is no form for you now.")}</p>
    </Cajetin.empty>

    <section :if={@fill != []} id="forms-fill" class="cj-card" aria-labelledby="forms-fill-title">
      <h2 id="forms-fill-title" class="cj-key-header">{gettext("Forms to fill in")}</h2>
      <ul class="cj-today-list">
        <li :for={form <- @fill} id={"fill-#{form.id}"} class="cj-key-row cj-entry-row">
          <p class="cj-today-title cj-form-text">
            <.link navigate={~p"/n/#{@network}/forms/#{form.id}"}>{form.name}</.link>
          </p>
          <p :if={form[:description]} class="cj-today-text cj-form-text">
            <span class="cj-form-lines">{form.description}</span>
          </p>
        </li>
      </ul>
    </section>

    <section
      :if={@managed != []}
      id="forms-managed"
      class="cj-card"
      aria-labelledby="forms-managed-title"
    >
      <h2 id="forms-managed-title" class="cj-key-header">{gettext("Forms you manage")}</h2>
      <ul class="cj-today-list">
        <li :for={form <- @managed} id={"managed-#{form.id}"} class="cj-key-row cj-entry-row">
          <p class="cj-today-title cj-form-text">
            <.link patch={here(@network, %{"form" => form.id})}>{form.name}</.link>
          </p>
          <p class="cj-small cj-form-meta">
            <.mark state={form.state} />
            <span>{form.area}</span>
            <span data-waiting={form.waiting}>
              {ngettext("%{count} submission waiting", "%{count} submissions waiting", form.waiting)}
            </span>
          </p>
        </li>
      </ul>
    </section>
    """
  end

  defp desk(assigns) do
    ~H"""
    <Cajetin.page_header title={@desk.name} />
    <div id="form-desk" class="cj-card">
      <div class="cj-strip">
        <Cajetin.strip_cell label={gettext("State")}>
          <.mark state={@desk.state} />
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Area")}>
          <span class="cj-form-text">{@desk.area}</span>
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Visibility")} grow={2}>
          {visibility(@desk.visibility)}
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Daily limit")} grow={2}>
          <span id="form-limit">
            {gettext("%{sent} of %{limit} today (UTC)",
              sent: Format.number(@desk.sent_today),
              limit: Format.number(@desk.daily_limit)
            )}
          </span>
        </Cajetin.strip_cell>
      </div>
      <div class="cj-pad cj-stack">
        <div>
          <p class="cj-label">{gettext("Address to share")}</p>
          <p id="form-address" class="cj-form-text"><code>{address(@network, @desk.id)}</code></p>
        </div>
        <div class="cj-actions">
          <button
            type="button"
            id="form-copy"
            data-copied={gettext("Copied")}
            class="cj-btn cj-btn-ghost"
            phx-click={JS.dispatch("tejente:copy", to: "#form-address")}
          >
            {gettext("Copy the address")}
          </button>
          <.link
            :if={@desk.state == :published}
            id="form-open"
            class="cj-btn cj-btn-ghost"
            navigate={~p"/n/#{@network}/forms/#{@desk.id}"}
          >
            {gettext("Fill it in")}
          </.link>
          <button
            :if={@desk.state == :published and not @read_only}
            type="button"
            id="form-pause"
            class="cj-btn cj-btn-ghost"
            phx-click="pause"
          >
            {gettext("Pause")}
          </button>
          <button
            :if={@desk.state == :paused and !@desk.draft_version and not @read_only}
            type="button"
            id="form-resume"
            class="cj-btn"
            phx-click="resume"
          >
            {gettext("Resume")}
          </button>
        </div>
        <p :if={@desk.state == :paused and @desk.draft_version} id="form-draft" class="cj-small">
          {draft_text()}
        </p>
      </div>
    </div>

    <FormLinks.section
      desk={@desk}
      new_link={@new_link}
      request={@link_request}
      confirm={@confirm}
      read_only={@read_only}
      bag={here(@network, %{"form" => @desk.id})}
    />

    <h2 class="cj-form-title">{gettext("What was sent")}</h2>
    <form id="bag-filters" class="cj-list-filters" phx-change="filter" phx-submit="filter">
      <Cajetin.filter_bar>
        <div class="cj-field">
          <label for="f-state">{gettext("State")}</label>
          <select id="f-state" name="f[state]">
            <option value="">{gettext("All")}</option>
            <option
              :for={state <- ~w(received processed spam deleted)}
              value={state}
              selected={@filters["state"] == state}
            >
              {elem(state_mark(String.to_existing_atom(state)), 1)}
            </option>
          </select>
        </div>
        <div class="cj-field">
          <label for="f-origin">{gettext("Origin")}</label>
          <select id="f-origin" name="f[origin]">
            <option value="">{gettext("All")}</option>
            <option
              :for={from <- ~w(agent web link)}
              value={from}
              selected={@filters["origin"] == from}
            >
              {origin(String.to_existing_atom(from))}
            </option>
          </select>
        </div>
        <div :if={@desk.links != []} class="cj-field">
          <label for="f-link">{gettext("Open link")}</label>
          <select id="f-link" name="f[link]">
            <option value="">{gettext("All")}</option>
            <option
              :for={link <- @desk.links}
              value={link.id}
              selected={@filters["link"] == link.id}
            >
              {link.name}
            </option>
          </select>
        </div>
        <div class="cj-field">
          <label for="f-from">{gettext("From")}</label>
          <input id="f-from" type="date" name="f[from]" value={@filters["from"]} />
        </div>
        <div class="cj-field">
          <label for="f-to">{gettext("To")}</label>
          <input id="f-to" type="date" name="f[to]" value={@filters["to"]} />
        </div>
      </Cajetin.filter_bar>
    </form>

    <div
      :if={Enum.any?(@desk.links, &(&1.id == @filters["link"])) and !@preview and not @read_only}
      class="cj-actions"
    >
      <button type="button" id="bag-spam-link" class="cj-btn cj-btn-ghost" phx-click="spam_link">
        {gettext("List what came by this link as spam")}
      </button>
    </div>
    <div :if={@picked != [] and !@preview and not @read_only} class="cj-actions">
      <button type="button" id="bag-spam" class="cj-btn cj-btn-ghost" phx-click="spam_list">
        {ngettext(
          "Mark %{count} ticked as spam",
          "Mark %{count} ticked as spam",
          length(@picked)
        )}
      </button>
    </div>
    <div
      :if={@preview}
      id="spam-preview"
      class="cj-notice cj-warn cj-stack"
      role="group"
      aria-labelledby="spam-preview-title"
    >
      <p id="spam-preview-title">
        {gettext(
          "Mark these as spam? This cannot be undone, and their data is removed for good after 30 days."
        )}
      </p>
      <p :if={@preview_more} id="spam-more">
        {gettext("These are the first 100: list again afterwards for the rest.")}
      </p>
      <ul>
        <li :for={p <- @preview} data-case={p.case}>
          {said(@sent, @names, p.submission_id)}: {becomes(p.case)}
        </li>
      </ul>
      <div class="cj-actions">
        <button
          type="button"
          id="spam-none"
          class="cj-btn cj-btn-ghost"
          phx-click="spam_none"
          phx-mounted={JS.focus()}
        >
          {gettext("Cancel")}
        </button>
        <button type="button" id="spam-all" class="cj-btn cj-btn-danger" phx-click="spam_all">
          {gettext("Mark as spam")}
        </button>
      </div>
    </div>

    <Cajetin.empty :if={@sent == []}>
      <p id="bag-empty">{gettext("Nothing here.")}</p>
    </Cajetin.empty>
    <div :if={@sent != []} id="bag" class="cj-card">
      <Cajetin.list_row
        :for={s <- @sent}
        id={s.id}
        dom_id={"sent-#{s.id}"}
        open={@open == s.id}
      >
        <:leading :if={not @read_only and s.state in [:received, :processed]}>
          <input
            type="checkbox"
            id={"pick-#{s.id}"}
            checked={s.id in @picked}
            phx-click="pick"
            phx-value-id={s.id}
            aria-label={gettext("Tick the submission of %{when}", when: said(@sent, @names, s.id))}
          />
        </:leading>
        <:summary>
          <span class="cj-form-meta">
            <.mark state={s.state} />
            <strong>{moment(s.submitted_at)}</strong>
            <span class="cj-form-text">{sender(s, @names)}</span>
          </span>
        </:summary>
        <.submission
          network={@network}
          sent={s}
          opens={s.version in @opening}
          fields={Map.get(@versions, s.version, [])}
          names={@names}
          confirm={@confirm}
          read_only={@read_only}
        />
      </Cajetin.list_row>
    </div>
    <div :if={@more} class="cj-more">
      <button type="button" id="bag-more" class="cj-btn cj-btn-ghost" phx-click="more">
        {gettext("Show 20 more")}
      </button>
    </div>
    """
  end

  # what the button does: of a form with destination, it opens the case of one that has none
  defp process_label(%{case_error: _}, _opens), do: gettext("Try again")
  defp process_label(_sent, true), do: gettext("Open its case")
  defp process_label(_sent, false), do: gettext("Mark as done")

  defp submission(assigns) do
    ~H"""
    <p :if={@sent[:link_name]} class="cj-notice cj-warn cj-form-text" data-origin>
      ! {Submitted.origin_text(@sent.link_name)}
    </p>
    <p class="cj-small cj-form-meta">
      <span>{gettext("Version %{number}", number: @sent.version)}</span>
      <span>{origin(@sent.origin)}</span>
      <span class="cj-form-text"><code>{@sent.id}</code></span>
    </p>
    <p :if={@sent[:case_id]} class="cj-small">
      <.link id={"case-of-#{@sent.id}"} navigate={~p"/n/#{@network}/cases/#{@sent.case_id}"}>
        {gettext("Its case")}
      </.link>
    </p>
    <p :if={@sent[:case_error]} id={"not-opened-#{@sent.id}"} class="cj-small cj-form-text">
      ! {gettext("Its case could not be opened: %{why}", why: @sent.case_error)}
    </p>
    <p :if={!@sent[:data]} class="cj-small">{gettext("Its data was removed.")}</p>
    <dl :if={@sent[:data]} class="cj-form-values">
      <div :for={field <- @fields}>
        <dt class="cj-label">{field.label}</dt>
        <dd>
          <span class="cj-form-value">{FormInput.show(@sent.data.values[field.key], field.type)}</span>
        </dd>
      </div>
    </dl>
    <div :if={not @read_only and @sent.state != :deleted} class="cj-actions">
      <button
        :if={@sent.state == :received}
        type="button"
        id={"process-#{@sent.id}"}
        class="cj-btn"
        phx-click="mark"
        phx-value-act="process"
        phx-value-id={@sent.id}
      >
        {process_label(@sent, @opens)}
      </button>
      <button
        :if={@sent.state in [:received, :processed]}
        type="button"
        id={"spam-#{@sent.id}"}
        class="cj-btn cj-btn-ghost"
        phx-click="ask"
        phx-value-act="spam"
        phx-value-id={@sent.id}
      >
        {gettext("Spam")}
      </button>
      <button
        type="button"
        id={"delete-#{@sent.id}"}
        class="cj-btn cj-btn-quiet cj-btn-danger"
        phx-click="ask"
        phx-value-act="delete"
        phx-value-id={@sent.id}
      >
        {gettext("Delete")}
      </button>
    </div>
    <.confirmation :if={match?({_, id} when id == @sent.id, @confirm)} confirm={@confirm} />
    """
  end

  defp confirmation(%{confirm: {act, id}} = assigns) do
    assigns = assign(assigns, act: act, id: id)

    ~H"""
    <div id="confirm" class="cj-notice cj-warn cj-stack" role="group" aria-labelledby="confirm-text">
      <p id="confirm-text">
        {if @act == "spam",
          do:
            gettext(
              "Mark it as spam? This cannot be undone, and its data is removed for good after 30 days."
            ),
          else: gettext("Delete its data? It is removed now, for good: nobody can get it back.")}
      </p>
      <div class="cj-actions">
        <button
          type="button"
          id="confirm-cancel"
          class="cj-btn cj-btn-ghost"
          phx-click="cancel"
          phx-mounted={JS.focus()}
        >
          {gettext("Cancel")}
        </button>
        <button
          type="button"
          id="confirm-ok"
          class="cj-btn cj-btn-danger"
          phx-click="mark"
          phx-value-act={@act}
          phx-value-id={@id}
        >
          {if @act == "spam", do: gettext("Mark as spam"), else: gettext("Delete for good")}
        </button>
      </div>
    </div>
    """
  end
end
