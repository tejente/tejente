defmodule TejenteWeb.InboxLive do
  @moduledoc """
  Decidir (WB9, UX1, DQ1–DQ4, mock-ups Main and Movil): everything that waits for the member's
  decision as one list: proposals, open disputes, questions without an answer (asked or predicted by
  the use) and claims that expired or are about to. `ListPending` serves it and `decide` settles each
  item; the filters live in the address and the counter in the menu follows the network. Below, the
  weak questions of its areas (WB19, ADR-036) with a way to complete the wording.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Ingest.Application.DropLink
  alias Tejente.Knowledge.Search.Application.{Explore, ListPending}
  alias TejenteWeb.{Cajetin, Citations, Directory, Format, Net}

  @page 20

  @filters ~w(tipo q area quien plazo orden)
  @kind_atoms %{
    "propuestas" => :proposals,
    "disputas" => :disputes,
    "sin-respuesta" => :gaps,
    "caducan" => :expiry
  }
  @tiles ~w(propuestas disputas sin-respuesta caducan)
  @sorts %{"impacto" => :impact, "plazo" => :deadline, "antiguedad" => :age}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Decide"),
       error: nil,
       info: nil,
       dismissed: MapSet.new(),
       names: Directory.names(socket.assigns.current_actor, socket.assigns.network),
       items: [],
       filters: %{},
       citations: []
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = params |> Map.take(@filters) |> Map.reject(fn {_, v} -> v in [nil, ""] end)

    {:noreply,
     socket
     |> assign(filters: filters, open: nil, missing: nil, selected: MapSet.new(), error: nil)
     |> load(@page)}
  end

  # Reads pages until `want` items are shown, so deciding does not lose the reviewer's place.
  defp load(socket, want) do
    result = pages(socket, command(socket), want)
    bulk = for %{bulk?: true, id: id} <- result.items, into: MapSet.new(), do: id
    can_decide = result.areas != [] and not socket.assigns.read_only
    owner = socket.assigns.me.decides != []
    # A suspended network still shows them, read-only (WB19).
    weak = if owner, do: weak_questions(socket), else: []

    socket
    |> assign(
      items: result.items,
      total: result.total,
      counts: result.counts,
      areas: result.areas,
      cursor: result.next_cursor,
      selected: MapSet.intersection(socket.assigns.selected, bulk),
      owner: owner,
      can_decide: can_decide,
      weak_questions: weak,
      now: DateTime.utc_now()
    )
    |> cite()
  end

  # The citations of the open proposal (EV16): read for that one only.
  defp cite(%{assigns: %{open: open, items: items}} = socket) do
    proposal = Enum.find(items, &(&1.id == open and &1.type in [:new, :change]))
    assign(socket, citations: if(proposal, do: Citations.load(socket, open), else: []))
  end

  defp pages(socket, cmd, want, shown \\ []) do
    case Net.run(socket, :claim_explore, &ListPending.run/3, cmd) do
      {:ok, result} ->
        items = shown ++ result.items

        if result.next_cursor && length(items) < want,
          do: pages(socket, Map.put(cmd, :cursor, result.next_cursor), want, items),
          else: %{result | items: items}

      _ ->
        %{
          items: shown,
          total: length(shown),
          areas: [],
          next_cursor: nil,
          counts: %{proposals: 0, disputes: 0, gaps: 0, expiry: 0}
        }
    end
  end

  defp command(socket) do
    filters = socket.assigns.filters

    %{
      limit: @page,
      kind: Map.get(@kind_atoms, filters["tipo"]),
      area: filters["area"],
      origin: value(origins(), filters["quien"]),
      window: value(windows(), filters["plazo"]),
      text: filters["q"],
      names: socket.assigns.names,
      sort: Map.get(@sorts, filters["orden"], :impact)
    }
  end

  defp value(options, key) do
    case options[key] do
      {value, _label} -> value
      nil -> nil
    end
  end

  # Read-only suggestions: a question the network half answers (ADR-036, WB19).
  defp weak_questions(socket) do
    cmd = %{mode: :weak, limit: 5, areas: socket.assigns.me.decides}

    case Net.run(socket, :claim_explore, &Explore.run/3, cmd) do
      {:ok, %{items: items}} ->
        Enum.reject(items, &MapSet.member?(socket.assigns.dismissed, &1.question))

      _ ->
        []
    end
  end

  defp reload(socket), do: load(socket, max(length(socket.assigns.items), @page))

  @impl true
  def handle_info({:network_changed, _}, socket), do: {:noreply, reload(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  # ------------------------------------------------------------------ the list

  @impl true
  def handle_event("filter", %{"f" => params}, socket) do
    query = socket.assigns.filters |> Map.take(["tipo"]) |> Map.merge(params)
    query = Map.reject(query, fn {key, v} -> key not in @filters or default?(key, v) end)
    {:noreply, push_patch(socket, to: here(socket.assigns.network, query))}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    open = if socket.assigns.open != id, do: id
    {:noreply, socket |> assign(open: open, missing: nil, info: nil) |> cite()}
  end

  def handle_event("download_citation", params, %{assigns: %{open: open}} = socket)
      when is_binary(open) do
    case Citations.download(socket, open, params) do
      {:ok, socket} -> {:noreply, socket}
      {:gone, citations} -> {:noreply, assign(socket, citations: citations)}
    end
  end

  def handle_event("more", _params, socket),
    do: {:noreply, load(socket, length(socket.assigns.items) + @page)}

  def handle_event("select", %{"id" => id}, socket) do
    selected = socket.assigns.selected

    selected =
      if MapSet.member?(selected, id),
        do: MapSet.delete(selected, id),
        else: MapSet.put(selected, id)

    {:noreply, assign(socket, selected: selected)}
  end

  def handle_event("clear_selection", _params, socket),
    do: {:noreply, assign(socket, selected: MapSet.new())}

  # ------------------------------------------------------------------ decisions

  def handle_event("approve_selected", _params, socket),
    do: decide(socket, %{ids: MapSet.to_list(socket.assigns.selected), action: :approve})

  def handle_event("approve", %{"id" => id}, socket),
    do: decide(socket, %{ids: [id], action: :approve})

  def handle_event("reject", %{"item" => id, "reject" => %{"reason" => reason}}, socket),
    do: with_reason(socket, id, reason, %{ids: [id], action: :reject})

  def handle_event("keep", %{"id" => id}, socket),
    do: decide(socket, %{ids: [id], action: :approve})

  def handle_event("uphold", %{"item" => id, "uphold" => %{"reason" => reason}}, socket),
    do: with_reason(socket, id, reason, %{ids: [id], action: :archive})

  def handle_event("renew", %{"id" => id}, socket),
    do: decide(socket, %{ids: [id], action: :renew})

  def handle_event("archive", %{"item" => id, "archive" => %{"reason" => reason}}, socket),
    do: with_reason(socket, id, reason, %{ids: [id], action: :archive})

  # A link an ingest suggested, dropped before approving (IN16).
  def handle_event("drop_link", %{"id" => id, "to" => to}, socket) do
    case Net.write(socket, :claim_decide, &DropLink.run/3, %{id: id, to: to}) do
      {:ok, _} ->
        {:noreply, socket |> assign(error: nil, info: gettext("Link removed.")) |> reload()}

      {:error, error} ->
        {:noreply, assign(socket, error: Net.message(error), info: nil)}
    end
  end

  def handle_event("close_gap", %{"id" => id}, socket),
    do: decide(socket, %{ids: [id], action: :close_gap, close_reason: :not_applicable})

  # Dismissing a prediction is memory: closed as duplicate, `likely_gaps` does not
  # predict it again (ADR-036/038).
  def handle_event("dismiss_predicted", %{"id" => id}, socket),
    do: decide(socket, %{ids: [id], action: :close_gap, close_reason: :duplicate})

  # Session only: a dismissal is not knowledge and there is no entity for it.
  def handle_event("dismiss_weak", %{"question" => question}, socket) do
    dismissed = MapSet.put(socket.assigns.dismissed, question)
    {:noreply, socket |> assign(dismissed: dismissed) |> reload()}
  end

  defp with_reason(socket, id, reason, cmd) do
    case String.trim(reason) do
      "" -> {:noreply, assign(socket, missing: id, info: nil)}
      reason -> decide(socket, Map.put(cmd, :reason, reason))
    end
  end

  defp decide(socket, cmd) do
    case Net.write(socket, :claim_decide, &Decide.run/3, cmd) do
      {:ok, %{results: results}} ->
        failed = Enum.find(results, &(not &1.ok))

        socket =
          if failed,
            do: assign(socket, error: Net.message(failed.error), info: nil),
            else: assign(socket, error: nil, info: gettext("Done."), open: nil, missing: nil)

        {:noreply, reload(socket)}

      {:error, error} ->
        {:noreply, assign(socket, error: Net.message(error), info: nil)}
    end
  end

  # ------------------------------------------------------------------ addresses

  # What needs no place in the address.
  defp default?("orden", "impacto"), do: true
  defp default?(_key, value), do: value in [nil, ""]

  defp here(network, query) when map_size(query) == 0, do: "/n/#{network}/decide"
  defp here(network, query), do: "/n/#{network}/decide?" <> URI.encode_query(query)

  # The filters in words, each with the list without it (UX2).
  defp chips(network, filters) do
    for key <- ~w(tipo q area quien plazo), value = filters[key] do
      %{label: chip_label(key, value), path: here(network, Map.delete(filters, key))}
    end
  end

  defp chip_label("tipo", kind), do: kind_label(kind)
  defp chip_label("q", words), do: gettext("“%{words}”", words: words)
  defp chip_label("area", area), do: area
  defp chip_label("quien", who), do: label(origins(), who)
  defp chip_label("plazo", window), do: label(windows(), window)

  defp label(options, key) do
    case options[key] do
      {_value, label} -> label
      nil -> key
    end
  end

  defp contribute_href(network, question, about) do
    params =
      Enum.reject([question: question, about: about], fn {_key, value} -> value in [nil, ""] end)

    "/n/#{network}/contribute?" <> URI.encode_query(params)
  end

  # ------------------------------------------------------------------ words

  defp mark(:new), do: :new
  defp mark(:change), do: :change
  defp mark(:move), do: :move
  defp mark(:dispute), do: :disputed
  defp mark(:gap), do: :unanswered
  defp mark(:predicted), do: :predicted
  defp mark(:expiry), do: :expiring
  defp mark(:access), do: :new

  defp name(_names, nil), do: "—"
  defp name(names, actor_id), do: Map.get(names, actor_id, actor_id)

  defp brought(%{via: via} = item, names) when is_binary(via),
    do: gettext("Agent “%{agent}” · by %{name}", agent: via, name: name(names, item.who))

  defp brought(item, names), do: name(names, item.who)

  defp byline(%{type: :dispute} = item, names),
    do:
      gettext("%{who}: “%{reasons}”",
        who: brought(item, names),
        reasons: Enum.join(item.reasons, "; ")
      )

  defp byline(%{type: :gap, count: 0}, _names), do: gettext("Unanswered in the network")

  defp byline(%{type: :gap, count: count}, _names),
    do:
      ngettext(
        "Asked by %{count} person or agent",
        "Asked by %{count} people or agents",
        count
      )

  defp byline(%{type: :predicted}, _names), do: gettext("The network expects it to be asked")

  defp byline(%{type: :expiry, state: :expired} = item, _names),
    do: gettext("Expired on %{date}: renew or archive it", date: day(item.valid_until))

  defp byline(%{type: :expiry} = item, _names),
    do: gettext("Expires on %{date}: renew or archive it", date: day(item.valid_until))

  defp byline(%{type: :access} = item, names),
    do:
      gettext("%{who} asks for access (%{level})",
        who: brought(item, names),
        level: item.view.level
      )

  defp byline(item, names), do: brought(item, names)

  # Why it is where it is in the list, and whether it is urgent.
  defp why(%{type: :dispute, escalates_at: at}, now),
    do:
      {ngettext("It escalates in %{count} day", "It escalates in %{count} days", days(at, now)),
       soon?(at, now)}

  defp why(%{type: :expiry, state: :expired}, _now), do: {gettext("Already expired"), true}

  defp why(%{type: :expiry, valid_until: until}, now),
    do:
      {ngettext("Expires in %{count} day", "Expires in %{count} days", days(until, now)),
       soon?(until, now)}

  defp why(%{dependents: n}, _now) when n >= 1,
    do: {ngettext("%{count} claim depends on it", "%{count} claims depend on it", n), false}

  defp why(%{at: %DateTime{} = at} = item, now) do
    case div(DateTime.diff(now, at), 86_400) do
      waiting when waiting > 7 -> {gettext("Waiting for %{count} days", count: waiting), false}
      _ -> {fresh(item.type), false}
    end
  end

  defp why(item, _now), do: {fresh(item.type), false}

  defp fresh(type) when type in [:gap, :predicted], do: gettext("Not yet answered")
  defp fresh(_type), do: gettext("New, no dependencies")

  defp days(at, now), do: max(ceil(DateTime.diff(at, now) / 86_400), 0)

  defp soon?(at, now), do: DateTime.diff(at, now) <= 2 * 86_400

  defp day(nil), do: "—"
  defp day(at), do: Format.date(at)

  defp link_verb(:depends_on), do: gettext("depends on")
  defp link_verb(:uses), do: gettext("uses")
  defp link_verb(:applies), do: gettext("applies")

  # The claim an item is about, when there is one to read.
  defp claim_id(%{type: type, view: view}) when type in [:change, :move], do: view[:about]
  defp claim_id(%{type: :dispute, view: view}), do: view[:claim]
  defp claim_id(%{type: :expiry, id: id}), do: id
  defp claim_id(_item), do: nil

  defp kind_attr(type) when type in [:new, :change, :move], do: "data-proposal"
  defp kind_attr(type), do: "data-#{type}"

  # ------------------------------------------------------------------ render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:decide} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("To decide")}
        intro={
          gettext("What waits for your decision in the areas you answer for, the most urgent first.")
        }
      >
        <:actions>
          <.link id="to-today" class="cj-today-link" navigate={~p"/n/#{@network}/today"}>
            {gettext("Today: everything that waits for your agents")} →
          </.link>
        </:actions>
      </Cajetin.page_header>
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <Cajetin.tiles tiles={tiles(@network, @filters, @counts)} />

      <form id="pending-filters" class="cj-list-filters" phx-change="filter" phx-submit="filter">
        <Cajetin.search_box
          id="f-q"
          name="f[q]"
          label={gettext("Search what is pending")}
          value={@filters["q"]}
          placeholder={gettext("Search by words: the text, who brings it, the reason")}
        />
        <Cajetin.filter_bar>
          <.choice
            name="area"
            label={gettext("Area")}
            value={@filters["area"]}
            any={gettext("All of mine")}
          >
            <option :for={a <- @areas} value={a} selected={@filters["area"] == a}>{a}</option>
          </.choice>
          <.choice
            name="quien"
            label={gettext("Who brings it")}
            value={@filters["quien"]}
            any={gettext("Any")}
          >
            <option
              :for={key <- ~w(agente persona red)}
              value={key}
              selected={@filters["quien"] == key}
            >
              {label(origins(), key)}
            </option>
          </.choice>
          <.choice
            name="plazo"
            label={gettext("Time limit")}
            value={@filters["plazo"]}
            any={gettext("Any")}
          >
            <option :for={key <- ~w(2 7 viejas)} value={key} selected={@filters["plazo"] == key}>
              {label(windows(), key)}
            </option>
          </.choice>
          <.choice name="orden" label={gettext("Sort")} value={@filters["orden"]}>
            <option value="impacto">{gettext("What affects the most")}</option>
            <option value="plazo" selected={@filters["orden"] == "plazo"}>
              {gettext("Escalates first")}
            </option>
            <option value="antiguedad" selected={@filters["orden"] == "antiguedad"}>
              {gettext("Oldest")}
            </option>
          </.choice>
        </Cajetin.filter_bar>
      </form>

      <Cajetin.count_line
        id="pending-count"
        text={count_text(@total)}
        chips={chips(@network, @filters)}
        clear_path={here(@network, Map.take(@filters, ["orden"]))}
      />

      <div :if={MapSet.size(@selected) > 0} id="selection" class="cj-selection">
        <strong>
          {ngettext(
            "%{count} proposal selected",
            "%{count} proposals selected",
            MapSet.size(@selected)
          )}
        </strong>
        <button type="button" id="approve-selected" class="cj-btn" phx-click="approve_selected">
          {gettext("Approve the selected")}
        </button>
        <button type="button" class="cj-btn cj-btn-quiet" phx-click="clear_selection">
          {gettext("Clear the selection")}
        </button>
        <span>
          {gettext("Only new ones that nothing depends on are approved in bulk.")}
        </span>
      </div>

      <Cajetin.empty :if={@items == []}>
        <p>
          <strong>
            {if Enum.sum(Map.values(@counts)) == 0,
              do: gettext("Nothing pending."),
              else: gettext("Nothing matches the filters.")}
          </strong>
        </p>
        <p>{gettext("Your agents keep working. What they propose will appear here.")}</p>
      </Cajetin.empty>

      <div :if={@items != []} class="cj-card">
        <Cajetin.list_row
          :for={item <- @items}
          id={item.id}
          dom_id={"row-#{item.id}"}
          open={@open == item.id}
          {%{kind_attr(item.type) => item.id}}
        >
          <:leading>
            <%!-- the label is the 44 px target of the checkbox --%>
            <label :if={@can_decide and item.bulk?} class="cj-check-hit">
              <input
                type="checkbox"
                id={"select-#{item.id}"}
                checked={MapSet.member?(@selected, item.id)}
                phx-click="select"
                phx-value-id={item.id}
                aria-label={gettext("Select to approve in bulk")}
              />
            </label>
          </:leading>
          <:summary>
            <.summary item={item} names={@names} now={@now} />
          </:summary>
          <.detail
            item={item}
            names={@names}
            network={@network}
            can_decide={@can_decide}
            missing={@missing}
            citations={@citations}
          />
        </Cajetin.list_row>
      </div>

      <Cajetin.more_button
        :if={@items != []}
        id="pending-more"
        shown={length(@items)}
        total={@total}
        more={@cursor != nil}
      />

      <.weak
        :if={@owner and @weak_questions != []}
        questions={@weak_questions}
        network={@network}
        read_only={@read_only}
      />
    </Layouts.net>
    """
  end

  defp origins do
    %{
      "agente" => {:agent, gettext("An agent")},
      "persona" => {:person, gettext("A person")},
      "red" => {:network, gettext("The network (by use)")}
    }
  end

  defp windows do
    %{
      "2" => {:in_2d, gettext("Escalates in 2 days")},
      "7" => {:in_7d, gettext("In 7 days")},
      "viejas" => {:waiting_7d, gettext("Waiting more than 7 days")}
    }
  end

  defp kind_label("propuestas"), do: gettext("Proposals")
  defp kind_label("disputas"), do: gettext("Disputes")
  defp kind_label("sin-respuesta"), do: gettext("Unanswered")
  defp kind_label("caducan"), do: gettext("Expiring")
  defp kind_label(other), do: other

  defp count_text(total),
    do: ngettext("%{shown} item", "%{shown} items", total, shown: Format.number(total))

  defp tiles(network, filters, counts) do
    all = %{
      id: "tile-all",
      label: gettext("All"),
      count: Enum.sum(Map.values(counts)),
      path: here(network, Map.delete(filters, "tipo")),
      selected: is_nil(filters["tipo"])
    }

    types =
      for key <- @tiles do
        %{
          id: "tile-" <> key,
          label: kind_label(key),
          count: counts[@kind_atoms[key]],
          path: here(network, Map.put(filters, "tipo", key)),
          selected: filters["tipo"] == key
        }
      end

    [all | types]
  end

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: nil
  attr :any, :string, default: nil
  slot :inner_block, required: true

  defp choice(assigns) do
    ~H"""
    <div class="cj-field">
      <label for={"f-" <> @name}>{@label}</label>
      <select id={"f-" <> @name} name={"f[#{@name}]"}>
        <option :if={@any} value="">{@any}</option>
        {render_slot(@inner_block)}
      </select>
    </div>
    """
  end

  defp summary(assigns) do
    {text, urgent} = why(assigns.item, assigns.now)
    assigns = assign(assigns, why: text, urgent: urgent)

    ~H"""
    <span class="cj-pending-row">
      <span>
        <Cajetin.state_mark state={mark(@item.type)} />
        <span class="cj-pending-text">{@item.text}</span>
        <span class="cj-w-sub">{byline(@item, @names)}</span>
      </span>
      <span>{@item.area}</span>
      <span class={["cj-pending-why", @urgent && "is-urgent"]}>{@why}</span>
    </span>
    """
  end

  attr :item, :map, required: true
  attr :names, :map, required: true
  attr :network, :string, required: true
  attr :can_decide, :boolean, required: true
  attr :missing, :string, default: nil
  attr :citations, :list, required: true

  defp detail(assigns) do
    ~H"""
    <p class="cj-pending-statement">{@item.text}</p>
    <p :if={@item.current_text} class="cj-pending-before">
      <span class="cj-label">{gettext("Today it says")}</span><br />{@item.current_text}
    </p>
    <div class="cj-strip">
      <Cajetin.strip_cell
        :if={@item.type not in [:gap, :predicted, :expiry]}
        label={gettext("Who")}
        grow={2}
      >
        {brought(@item, @names)}
      </Cajetin.strip_cell>
      <Cajetin.strip_cell label={gettext("Area")}>{@item.area}</Cajetin.strip_cell>
      <Cajetin.strip_cell :if={@item.source} label={gettext("Source")} grow={3}>
        {@item.source}
      </Cajetin.strip_cell>
      <Cajetin.strip_cell :if={@item.type == :dispute} label={gettext("Escalates on")} grow={2}>
        {day(@item.escalates_at)}
      </Cajetin.strip_cell>
      <Cajetin.strip_cell :if={@item.type == :expiry} label={gettext("Expires")} grow={2}>
        {day(@item.valid_until)}
      </Cajetin.strip_cell>
    </div>
    <Citations.section :if={@item.type in [:new, :change]} citations={@citations} />
    <p :if={@item.type == :dispute}>
      {gettext("Reason: %{reasons}", reasons: Enum.join(@item.reasons, "; "))}
    </p>
    <p :if={@item.view[:questions] not in [nil, []]} class="cj-label" data-questions={@item.id}>
      {gettext("It will answer: %{questions}", questions: Enum.join(@item.view.questions, " · "))}
    </p>
    <p :if={@item.view[:links] not in [nil, []]} class="cj-label" data-links={@item.id}>
      {gettext("Links:")}
      <span :for={{l, i} <- Enum.with_index(@item.view.links)} data-link={l.to} title={l.reason}>
        <span :if={i > 0}> · </span>
        {link_verb(l.type)} → {gettext("“%{text}”", text: l.text)}
        <strong :if={l.inherits_doubt}>! {gettext("would inherit doubt")}</strong>
        <button
          :if={@can_decide}
          type="button"
          id={"drop-link-#{@item.id}-#{l.to}"}
          phx-click="drop_link"
          phx-value-id={@item.id}
          phx-value-to={l.to}
          aria-label={gettext("Remove this link")}
          title={gettext("Remove this link")}
        >
          ×
        </button>
      </span>
    </p>
    <p :if={@item.view[:gap] && @item.type in [:new, :change, :move]} class="cj-label">
      {gettext("It closes the gap: “%{question}”", question: @item.view.gap.question)}
    </p>
    <p :if={@item.view[:possible_answer]}>
      {gettext("Perhaps it answers it:")}
      <.link navigate={"/n/#{@network}/claims/#{@item.view.possible_answer.claim_id}"}>
        {@item.view.possible_answer.text}
      </.link>
    </p>
    <p :if={@item.type not in [:gap, :predicted, :access]} class="cj-small">
      {impact(@item.dependents)}
    </p>
    <div class="cj-actions">
      <.actions :if={@can_decide} item={@item} />
      <.link
        :if={@item.type in [:gap, :predicted]}
        class="cj-btn"
        navigate={contribute_href(@network, @item.text, nil)}
      >
        {gettext("Answer")}
      </.link>
      <.link :if={claim_id(@item)} navigate={"/n/#{@network}/claims/#{claim_id(@item)}"}>
        {gettext("See the claim →")}
      </.link>
    </div>
    <Cajetin.notice :if={@missing == @item.id} kind={:error}>
      ! {gettext("Write the reason.")}
    </Cajetin.notice>
    """
  end

  defp impact(0), do: gettext("Nothing depends on it.")

  defp impact(n),
    do:
      ngettext(
        "If it changes, %{count} claim that depends on it is notified.",
        "If it changes, %{count} claims that depend on it are notified.",
        n
      )

  attr :item, :map, required: true

  # An access request is decided with the person's agent: there is no web screen for it (ADR-069).
  defp actions(%{item: %{type: :access}} = assigns) do
    ~H"""
    <p class="cj-small">{gettext("Decide it from your agent, with decide.")}</p>
    """
  end

  defp actions(%{item: %{type: type}} = assigns) when type in [:new, :change, :move] do
    ~H"""
    <Cajetin.button id={"approve-#{@item.id}"} phx-click="approve" phx-value-id={@item.id}>
      {if @item.type == :new, do: gettext("Approve"), else: gettext("Approve the change")}
    </Cajetin.button>
    <.reason_form
      id={@item.id}
      action="reject"
      hint={gettext("Reason for rejecting")}
      button={gettext("Reject")}
    />
    """
  end

  # Archived or merged while disputed: neither answer changes the claim, so each says what it does (DI9).
  # A duplicate is upheld by merging, and an archived claim cannot be merged: it is only dismissed.
  defp actions(%{item: %{type: :dispute, state: :archived}} = assigns) do
    ~H"""
    <Cajetin.button id={"keep-#{@item.id}"} phx-click="keep" phx-value-id={@item.id}>
      {gettext("Dismiss the dispute: it stays archived")}
    </Cajetin.button>
    <.reason_form
      :if={@item.dispute_type != :duplicate}
      id={@item.id}
      action="uphold"
      hint={gettext("Why they are right")}
      button={gettext("They are right: close, it stays archived")}
    />
    """
  end

  # Upholding a duplicate is a merge (DI7), which has no screen: only the agent does it.
  defp actions(%{item: %{type: :dispute, dispute_type: :duplicate}} = assigns) do
    ~H"""
    <Cajetin.button id={"keep-#{@item.id}"} phx-click="keep" phx-value-id={@item.id}>
      {gettext("The claim stands")}
    </Cajetin.button>
    <p id={"merge-#{@item.id}"} class="cj-small">
      {if @item.against_archived?,
        do: gettext("The other claim is archived: there is nothing to merge."),
        else: gettext("If they are right, merge the claims from your agent, with decide.")}
    </p>
    """
  end

  defp actions(%{item: %{type: :dispute}} = assigns) do
    ~H"""
    <Cajetin.button id={"keep-#{@item.id}"} phx-click="keep" phx-value-id={@item.id}>
      {gettext("The claim stands")}
    </Cajetin.button>
    <.reason_form
      id={@item.id}
      action="uphold"
      hint={gettext("Why it is archived")}
      button={gettext("They are right: archive")}
    />
    """
  end

  defp actions(%{item: %{type: :expiry}} = assigns) do
    ~H"""
    <Cajetin.button id={"renew-#{@item.id}"} phx-click="renew" phx-value-id={@item.id}>
      {gettext("Renew")}
    </Cajetin.button>
    <.reason_form
      id={@item.id}
      action="archive"
      hint={gettext("Why it is archived")}
      button={gettext("Archive")}
    />
    """
  end

  defp actions(%{item: %{type: :gap}} = assigns) do
    ~H"""
    <Cajetin.button id={"close-#{@item.id}"} quiet phx-click="close_gap" phx-value-id={@item.id}>
      {gettext("Not applicable: close")}
    </Cajetin.button>
    """
  end

  defp actions(%{item: %{type: :predicted}} = assigns) do
    ~H"""
    <Cajetin.button
      id={"dismiss-predicted-#{@item.id}"}
      quiet
      phx-click="dismiss_predicted"
      phx-value-id={@item.id}
    >
      {gettext("Dismiss")}
    </Cajetin.button>
    """
  end

  attr :id, :string, required: true
  attr :action, :string, required: true
  attr :hint, :string, required: true
  attr :button, :string, required: true

  defp reason_form(assigns) do
    ~H"""
    <form id={"#{@action}-#{@id}"} phx-submit={@action} class="cj-reason">
      <input type="hidden" name="item" value={@id} />
      <input name={"#{@action}[reason]"} placeholder={@hint} aria-label={@hint} />
      <Cajetin.button type="submit" danger>{@button}</Cajetin.button>
    </form>
    """
  end

  attr :questions, :list, required: true
  attr :network, :string, required: true
  attr :read_only, :boolean, required: true

  defp weak(assigns) do
    ~H"""
    <section class="cj-stack">
      <h2 class="text-xl font-bold">
        {gettext("Questions that find no claim (%{count})", count: length(@questions))}
      </h2>
      <p class="cj-label">
        {gettext(
          "The network has something similar, but it does not answer it. Add the phrasing people use."
        )}
      </p>
      <article
        :for={{w, i} <- Enum.with_index(@questions)}
        class="cj-card cj-pad"
        data-weak={w.question}
      >
        <p class="font-bold">{w.question}</p>
        <p :if={w[:claim_text]} class="cj-hint">
          {gettext("It looks like:")}
          <.link navigate={"/n/#{@network}/claims/#{w.claim_id}"}>{w.claim_text}</.link>
        </p>
        <p class="cj-hint">{gettext("What was found does not fully answer it.")}</p>
        <div class="cj-actions">
          <Cajetin.button
            :if={!@read_only}
            id={"weak-form-#{i}"}
            navigate={contribute_href(@network, w.question, w[:claim_id])}
          >
            {gettext("Add a phrasing")}
          </Cajetin.button>
          <Cajetin.button
            :if={!@read_only}
            id={"weak-dismiss-#{i}"}
            quiet
            phx-click="dismiss_weak"
            phx-value-question={w.question}
          >
            {gettext("Dismiss")}
          </Cajetin.button>
        </div>
        <p :if={@read_only} class="cj-label">{gettext("The network is read-only.")}</p>
      </article>
    </section>
    """
  end
end
