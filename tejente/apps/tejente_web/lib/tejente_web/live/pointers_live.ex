defmodule TejenteWeb.PointersLive do
  @moduledoc """
  Pointers (SPRINT-026, PT35, ADR-063): the panel of the arrows to live data, with the health of each. The list
  filters by status (ok, broken, stale, waiting for approval), area and words; the card shows the instructions
  that rule, the destination, the claims and entities hung on it and its history, and lets whoever writes verify
  it or mark it broken with a reason, and the owner of the area retire it. Proposals and changes of instructions
  are approved where they already are: the review queue, with `decide`.

  Routes: `/pointers` (`?status=&area=&q=`) and `/pointers/:id`.

  Nothing is decided here: the use cases answer, and the screen shows what they answer. A pointer in an area or
  to a destination the person does not see is not there. It follows the network (`:network_changed`).
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Pointers.Application.{Get, Retire, Search, Verify}
  alias Tejente.Knowledge.Subscriptions.Application.ListAreas
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias TejenteWeb.{Cajetin, Format, Net}

  @statuses ~w(ok broken stale pending)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("Pointers"),
       error: nil,
       filters: %{"status" => "", "area" => "", "q" => ""},
       pointers: [],
       total: 0,
       cursor: nil,
       pointer: nil,
       panel: nil,
       areas: [],
       names: %{},
       can_write: Net.can?(socket, :pointer_write)
     )
     |> load_areas()
     |> people()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = assign(socket, error: nil, panel: nil, pointer: nil)

    case socket.assigns.live_action do
      :index ->
        filters = Map.new(["status", "area", "q"], &{&1, String.trim(params[&1] || "")})
        {:noreply, socket |> assign(filters: filters) |> list(nil)}

      :show ->
        {:noreply, load(socket, params["id"])}
    end
  end

  @impl true
  def handle_info({:network_changed, _}, %{assigns: %{live_action: :index}} = socket),
    do: {:noreply, list(socket, nil)}

  def handle_info({:network_changed, _}, %{assigns: %{pointer: %{id: id}}} = socket),
    do: {:noreply, load(socket, id)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # ── reads ───────────────────────────────────────────────────────────────────────────────────

  defp list(socket, cursor) do
    case Net.run(socket, :pointer_read, &Search.run/3, command(socket.assigns.filters, cursor)) do
      {:ok, found} ->
        before = if cursor, do: socket.assigns.pointers, else: []

        assign(socket,
          pointers: before ++ found.pointers,
          total: found.total,
          cursor: found.next_cursor
        )

      {:error, error} ->
        assign(socket, pointers: [], total: 0, cursor: nil, error: Net.message(error))
    end
  end

  defp command(filters, cursor) do
    %{limit: 20}
    |> put(:cursor, cursor)
    |> put(:text, filters["q"])
    |> put(:area, filters["area"])
    |> Map.merge(status_command(filters["status"]))
  end

  defp put(cmd, _key, value) when value in [nil, ""], do: cmd
  defp put(cmd, key, value), do: Map.put(cmd, key, value)

  defp status_command("ok"), do: %{health: :ok}
  defp status_command("broken"), do: %{health: :broken}
  defp status_command("stale"), do: %{health: :stale}
  defp status_command("pending"), do: %{state: :proposed}
  defp status_command(_all), do: %{}

  defp load(socket, id) do
    case Net.run(socket, :pointer_read, &Get.run(&1, &2, &3, %{card: true}), %{id: id}) do
      {:ok, pointer} ->
        assign(socket, pointer: pointer, page_title: pointer.name)

      {:error, error} ->
        socket
        |> put_flash(:error, Net.message(error))
        |> push_navigate(to: ~p"/n/#{socket.assigns.network}/pointers")
    end
  end

  defp load_areas(socket) do
    case Net.run(socket, :area_read, &ListAreas.run/3, %{depth: 5}) do
      {:ok, areas} -> assign(socket, areas: flatten(areas))
      _ -> socket
    end
  end

  defp flatten(areas),
    do: Enum.flat_map(areas, &[&1.id | flatten(Map.get(&1, :children) || [])])

  defp people(socket) do
    input = %{actor: socket.assigns.current_actor, network: socket.assigns.network}

    case ListDirectory.run(input) do
      {:ok, %{members: members}} ->
        assign(socket, names: Map.new(members, &{&1.actor_id, &1.name}))

      _ ->
        socket
    end
  end

  defp who(_names, "system:" <> _), do: gettext("the network")
  defp who(names, id), do: Map.get(names, id, id)

  # ── events ──────────────────────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("filter", %{"f" => form}, socket) do
    query = for key <- ["status", "area", "q"], value = form[key], value != "", do: {key, value}
    network = socket.assigns.network
    {:noreply, push_patch(socket, to: ~p"/n/#{network}/pointers?#{query}")}
  end

  def handle_event("more", _params, socket),
    do: {:noreply, list(socket, socket.assigns.cursor)}

  def handle_event("open", %{"panel" => panel}, socket) when panel in ["broken", "retire"],
    do: {:noreply, assign(socket, panel: panel, error: nil)}

  def handle_event("close", _params, socket),
    do: {:noreply, assign(socket, panel: nil, error: nil)}

  def handle_event("verify", _params, socket) do
    cmd = %{id: socket.assigns.pointer.id, outcome: :ok}
    act(socket, &Verify.run/3, cmd, gettext("Pointer verified."))
  end

  def handle_event("broken", %{"reason" => reason}, socket) do
    cmd = %{id: socket.assigns.pointer.id, outcome: :broken, reason: reason}
    act(socket, &Verify.run/3, cmd, gettext("Pointer marked broken. The owner is told."))
  end

  def handle_event("retire", %{"reason" => reason}, socket) do
    cmd = %{id: socket.assigns.pointer.id, reason: reason}
    act(socket, &Retire.run/3, cmd, gettext("Pointer retired."))
  end

  # What the person sends goes as it is; the use case decides and its refusal is shown.
  defp act(socket, use_case, cmd, done) do
    case Net.write(socket, :pointer_write, use_case, cmd) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(panel: nil, error: nil)
         |> put_flash(:info, done)
         |> load(cmd.id)}

      {:error, error} ->
        {:noreply, assign(socket, error: Net.message(error))}
    end
  end

  # ── view helpers ────────────────────────────────────────────────────────────────────────────

  defp status(%{state: :active, health: health}), do: health || :ok
  defp status(%{state: state}), do: state

  defp mark(:ok), do: {"✓", pgettext("pointer status", "ok"), "cj-active"}
  defp mark(:broken), do: {"!", pgettext("pointer status", "broken"), "cj-warn"}
  defp mark(:stale), do: {"●", pgettext("pointer status", "stale"), "cj-warn"}

  defp mark(:proposed),
    do: {"○", pgettext("pointer status", "waiting for approval"), "cj-todo"}

  defp mark(:retired), do: {"–", pgettext("pointer status", "retired"), "cj-expired"}
  defp mark(:rejected), do: {"–", pgettext("pointer status", "rejected"), "cj-expired"}

  defp status_option("ok"), do: mark(:ok) |> elem(1)
  defp status_option("broken"), do: mark(:broken) |> elem(1)
  defp status_option("stale"), do: mark(:stale) |> elem(1)
  defp status_option("pending"), do: mark(:proposed) |> elem(1)

  defp history_label(:proposed), do: pgettext("pointer history", "proposed")
  defp history_label(:approved), do: pgettext("pointer history", "approved")
  defp history_label(:rejected), do: pgettext("pointer history", "rejected")
  defp history_label(:edited), do: pgettext("pointer history", "edited")
  defp history_label(:revised), do: pgettext("pointer history", "change proposed")
  defp history_label(:revision_approved), do: pgettext("pointer history", "change approved")
  defp history_label(:revision_rejected), do: pgettext("pointer history", "change rejected")
  defp history_label(:linked), do: pgettext("pointer history", "linked")
  defp history_label(:unlinked), do: pgettext("pointer history", "unlinked")
  defp history_label(:retired), do: pgettext("pointer history", "retired")
  defp history_label(:verified), do: pgettext("pointer history", "verified")
  defp history_label(:marked_broken), do: pgettext("pointer history", "marked broken")
  defp history_label(:marked_stale), do: pgettext("pointer history", "became stale")
  defp history_label(:migrated), do: pgettext("pointer history", "migrated")
  defp history_label(:migrated_claim), do: pgettext("pointer history", "claim migrated")
  defp history_label(other), do: to_string(other)

  # The instructions of a revision, as label and text; the ones it has not are left out.
  defp instruction_rows(revision) do
    [
      {gettext("MCP"), mcp_text(revision[:mcp])},
      {gettext("Tool"), revision[:tool]},
      {gettext("Locator"), revision[:locator]},
      {gettext("Parameters"), params_text(revision[:params])},
      {gettext("Skill"), skill_text(revision[:skill])},
      {gettext("Procedure"), revision[:procedure]},
      {gettext("Access"), revision[:access_note]},
      {gettext("Contact (personal data)"), revision[:contact]}
    ]
    |> Enum.reject(fn {_label, text} -> text in [nil, ""] end)
  end

  defp mcp_text(nil), do: nil

  defp mcp_text(%{name: name} = mcp),
    do: Enum.join([name, mcp[:source]] |> Enum.reject(&is_nil/1), " · ")

  defp params_text(nil), do: nil

  defp params_text(params),
    do: Enum.map_join(Enum.sort(params), ", ", fn {k, v} -> "#{k}=#{v}" end)

  defp skill_text(nil), do: nil
  defp skill_text(%{area: area, name: name, channel: channel}), do: "#{area}/#{name} (#{channel})"

  defp datetime(nil), do: ""
  defp datetime(at), do: Format.datetime(at)

  defp link_path(network, %{type: :claim, id: id}), do: ~p"/n/#{network}/claims/#{id}"
  defp link_path(network, %{type: :entity, id: id}), do: ~p"/n/#{network}/entities/#{id}"

  attr :pointer, :map, required: true

  defp health_mark(assigns) do
    {symbol, word, kind} = mark(status(assigns.pointer))

    assigns =
      assign(assigns, symbol: symbol, word: word, kind: kind, status: status(assigns.pointer))

    ~H"""
    <span class={["cj-mark", @kind]} data-status={@status}>{@symbol} {@word}</span>
    """
  end

  # ── render ──────────────────────────────────────────────────────────────────────────────────

  @impl true
  def render(%{live_action: :index} = assigns) do
    assigns = assign(assigns, statuses: @statuses)

    ~H"""
    <Layouts.net flash={@flash} active={:pointers} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("Pointers")}
        intro={
          gettext(
            "Where the live data is and whether it still resolves. Your agents use them; here you check their health."
          )
        }
      />

      <Cajetin.notice :if={@error} kind={:warn}>! {@error}</Cajetin.notice>

      <form id="pointer-filters" phx-change="filter" phx-submit="filter" role="search">
        <Cajetin.search_box
          id="pointer-q"
          name="f[q]"
          label={gettext("Search pointers")}
          value={@filters["q"]}
          placeholder={gettext("Name or description")}
        />
        <Cajetin.filter_bar>
          <div class="cj-field">
            <label for="pointer-status">{gettext("Status")}</label>
            <select id="pointer-status" name="f[status]">
              <option value="">{gettext("All")}</option>
              <option :for={s <- @statuses} value={s} selected={@filters["status"] == s}>
                {status_option(s)}
              </option>
            </select>
          </div>
          <div class="cj-field">
            <label for="pointer-area">{gettext("Area")}</label>
            <select id="pointer-area" name="f[area]">
              <option value="">{gettext("All")}</option>
              <option :for={a <- @areas} value={a} selected={@filters["area"] == a}>{a}</option>
            </select>
          </div>
        </Cajetin.filter_bar>
      </form>

      <section id="pointer-results" aria-labelledby="pointer-results-title">
        <div class="cj-section-head mt-8 mb-3">
          <h2 id="pointer-results-title">{gettext("Results")}</h2>
        </div>
        <Cajetin.empty :if={@pointers == []}>
          <span id="pointers-empty">{gettext("No pointer matches.")}</span>
        </Cajetin.empty>
        <ul :if={@pointers != []} class="cj-ent-list">
          <li :for={p <- @pointers} id={p.id} data-pointer={p.name}>
            <.link navigate={~p"/n/#{@network}/pointers/#{p.id}"} class="cj-ent-link">
              <strong>{p.name}</strong>
              <.health_mark pointer={p} />
              <span class="cj-small">{p.area}</span>
              <span class="cj-small">{p.description}</span>
            </.link>
          </li>
        </ul>
        <p :if={@pointers != []} class="cj-small">
          {gettext("Showing %{shown} of %{total}",
            shown: Format.number(length(@pointers)),
            total: Format.number(@total)
          )}
        </p>
        <button :if={@cursor} type="button" class="cj-btn cj-btn-ghost" phx-click="more">
          {gettext("Show 20 more")}
        </button>
      </section>
    </Layouts.net>
    """
  end

  def render(%{pointer: nil} = assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:pointers} {net_assigns(assigns)}>
      <Cajetin.page_header title={gettext("Pointer")} />
    </Layouts.net>
    """
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        active: assigns.pointer.state == :active,
        owner?: assigns.pointer.area in assigns.me.decides
      )

    ~H"""
    <Layouts.net flash={@flash} active={:pointers} {net_assigns(assigns)}>
      <div class="cj-row">
        <.link navigate={~p"/n/#{@network}/pointers"}>← {gettext("Pointers")}</.link>
      </div>
      <Cajetin.page_header title={@pointer.name} intro={@pointer.description}>
        <:actions>
          <Cajetin.button
            :if={@active and @can_write}
            id="pointer-verify"
            type="button"
            phx-click="verify"
            disabled={@read_only}
          >
            {gettext("Verify: it works")}
          </Cajetin.button>
          <Cajetin.button
            :if={@active and @can_write and @panel != "broken"}
            id="pointer-broken"
            type="button"
            quiet
            phx-click="open"
            phx-value-panel="broken"
          >
            {gettext("Mark broken")}
          </Cajetin.button>
          <Cajetin.button
            :if={@active and @can_write and @owner? and @panel != "retire"}
            id="pointer-retire"
            type="button"
            danger
            phx-click="open"
            phx-value-panel="retire"
          >
            {gettext("Retire")}
          </Cajetin.button>
        </:actions>
      </Cajetin.page_header>

      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>
      <Cajetin.notice :if={@read_only} kind={:warn}>
        {gettext("The network is suspended: it can only be read.")}
      </Cajetin.notice>
      <Cajetin.notice :if={@pointer[:status] == :broken} id="pointer-warning" kind={:warn}>
        ! {gettext("Broken: agents are told not to use it. %{reason}",
          reason: @pointer[:broken_reason]
        )}
      </Cajetin.notice>
      <Cajetin.notice :if={@pointer[:status] == :stale} id="pointer-warning" kind={:warn}>
        ! {gettext("Stale: nobody has verified it for too long. Check it and verify it.")}
      </Cajetin.notice>

      <section
        :if={@panel}
        id="pointer-panel"
        class="cj-card cj-ent-pad"
        aria-labelledby="panel-title"
      >
        <h2 id="panel-title">
          {if @panel == "broken",
            do: gettext("Mark this pointer broken"),
            else: gettext("Retire this pointer")}
        </h2>
        <p :if={@panel == "retire"}>
          {gettext("It leaves every answer and what hangs on it is unlinked. This cannot be undone.")}
        </p>
        <form id="pointer-form" class="cj-w-form" phx-submit={@panel}>
          <Cajetin.field
            id="pointer-reason"
            name="reason"
            type="textarea"
            label={
              if @panel == "broken", do: gettext("What fails"), else: gettext("Why it is retired")
            }
            value=""
            required
            maxlength="1000"
          />
          <div class="cj-row">
            <Cajetin.button type="submit" danger={@panel == "retire"} disabled={@read_only}>
              {if @panel == "broken", do: gettext("Mark broken"), else: gettext("Retire for good")}
            </Cajetin.button>
            <Cajetin.button quiet type="button" phx-click="close">{gettext("Cancel")}</Cajetin.button>
          </div>
        </form>
      </section>

      <section id="pointer-card" class="cj-card cj-ent-pad" aria-labelledby="pointer-card-title">
        <h2 id="pointer-card-title">{gettext("The card")}</h2>
        <dl class="cj-ent-facts">
          <dt>{gettext("Health")}</dt>
          <dd id="pointer-health"><.health_mark pointer={@pointer} /></dd>
          <dt>{gettext("Area")}</dt>
          <dd>{@pointer.area}</dd>
          <dt>{gettext("Destination")}</dt>
          <dd id="pointer-destination">
            <.link navigate={~p"/n/#{@network}/entities/#{@pointer.destination_entity.id}"}>
              {@pointer.destination_entity.name}
            </.link>
            <span class="cj-small">{@pointer.destination_entity.type}</span>
          </dd>
          <dt>{gettext("Identifier")}</dt>
          <dd><code class="cj-key-prefix">{@pointer.id}</code></dd>
          <dt :if={@pointer[:last_verified_at]}>{gettext("Last verified")}</dt>
          <dd :if={@pointer[:last_verified_at]}>
            {datetime(@pointer[:last_verified_at])}
          </dd>
          <dt :if={@pointer[:broken_at]}>{gettext("Broken since")}</dt>
          <dd :if={@pointer[:broken_at]}>
            {datetime(@pointer[:broken_at])} · {who(@names, @pointer[:verified_by])}
          </dd>
        </dl>
      </section>

      <section id="pointer-instructions" aria-labelledby="pointer-instructions-title">
        <div class="cj-section-head mt-8 mb-3">
          <h2 id="pointer-instructions-title">{gettext("Instructions that rule")}</h2>
        </div>
        <Cajetin.empty :if={!@pointer[:current]}>
          <span>{gettext("No instructions have been approved yet.")}</span>
        </Cajetin.empty>
        <div :if={@pointer[:current]} class="cj-card cj-ent-pad">
          <p :if={instruction_rows(@pointer.current) == []} class="cj-small">
            {gettext("Its destination needs no instructions.")}
          </p>
          <dl class="cj-ent-facts">
            <%= for {label, text} <- instruction_rows(@pointer.current) do %>
              <dt>{label}</dt>
              <dd>{text}</dd>
            <% end %>
          </dl>
        </div>
        <p :if={@pointer[:pending]} id="pointer-pending" class="cj-small">
          {gettext(
            "A change of instructions waits for the owner. It is approved in the review queue, from your agent."
          )}
          <code class="cj-key-prefix">{@pointer.pending.id}</code>
        </p>
      </section>

      <section id="pointer-links" aria-labelledby="pointer-links-title">
        <div class="cj-section-head mt-8 mb-3">
          <h2 id="pointer-links-title">{gettext("Claims and entities that use it")}</h2>
        </div>
        <Cajetin.empty :if={@pointer.links == []}>
          <span>{gettext("Nothing is linked to this pointer.")}</span>
        </Cajetin.empty>
        <ul :if={@pointer.links != []} class="cj-ent-list">
          <li :for={l <- @pointer.links} data-link={l.id}>
            <.link navigate={link_path(@network, l)}>{l.label}</.link>
            <span class="cj-small">{l.area}</span>
            <span class="cj-small">{l.use_note}</span>
          </li>
        </ul>
      </section>

      <section id="pointer-history" aria-labelledby="pointer-history-title">
        <div class="cj-section-head mt-8 mb-3">
          <h2 id="pointer-history-title">{gettext("History")}</h2>
        </div>
        <div class="cj-table-wrap">
          <table class="cj-table">
            <thead>
              <tr>
                <th>{gettext("On")}</th>
                <th>{gettext("By")}</th>
                <th>{gettext("What")}</th>
                <th>{gettext("Reason")}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={h <- Enum.reverse(@pointer.history)} data-kind={h.kind}>
                <td>{datetime(h.at)}</td>
                <td>{who(@names, h.by)}</td>
                <td>{history_label(h.kind)}</td>
                <td>{h.reason || "—"}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </Layouts.net>
    """
  end
end
