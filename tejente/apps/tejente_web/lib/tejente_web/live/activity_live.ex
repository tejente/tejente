defmodule TejenteWeb.ActivityLive do
  @moduledoc """
  Actividad (AC2–AC6, mock-up `Actividad`): what the agents did in the network, what it could not
  answer and what it cost. `ListActivity` serves it, and it decides what each member may see: another
  person's question arrives with no text, so the screen has nothing to hide. Filters are in the
  address, rows open in place and pages are of 20.
  """
  use TejenteWeb, :live_view

  alias Tejente.Accounts.ApiKeys.Application.ListApiKeys
  alias Tejente.Accounts.OAuth.ListConnections
  alias Tejente.Knowledge.History.Application.ListActivity
  alias Tejente.Knowledge.Subscriptions.Application.ListAreas
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias TejenteWeb.{Cajetin, Costs, Format, Net}

  @page 20
  @filters ~w(alcance q agente accion resultado area cuando)
  @unidentified "sin_identificar"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Activity"),
       areas: areas(socket),
       names: names(socket),
       how: how(socket),
       filters: %{},
       items: [],
       total: 0,
       cursor: nil,
       tiles: %{},
       agents: [],
       unidentified: false,
       truncated: false,
       open: nil,
       error: nil
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = params |> Map.take(@filters) |> Map.reject(fn {_, v} -> v in [nil, ""] end)
    {:noreply, socket |> assign(filters: filters, open: nil, error: nil) |> load(@page)}
  end

  # ── reading ──────────────────────────────────────────────────────────────────────────────────

  defp load(socket, want) do
    case pages(socket, command(socket.assigns.filters, socket.assigns.names), want) do
      {:ok, result} ->
        assign(socket,
          items: result.items,
          total: result.total,
          cursor: result.next_cursor,
          tiles: result.tiles,
          agents: result.agents,
          unidentified: result.unidentified,
          truncated: result.truncated
        )

      {:error, error} ->
        assign(socket, items: [], total: 0, cursor: nil, tiles: %{}, error: Net.message(error))
    end
  end

  # The pages are read again from the first up to the number shown, so what changed meanwhile is
  # never repeated or lost.
  defp pages(socket, cmd, want, shown \\ []) do
    admin? = socket.assigns.admin
    run = fn d, a, c -> ListActivity.run(d, a, c, %{network_costs: admin?}) end

    case Net.run(socket, :claim_read, run, cmd) do
      {:ok, result} ->
        items = shown ++ result.items

        if result.next_cursor && length(items) < want,
          do: pages(socket, Map.put(cmd, :cursor, result.next_cursor), want, items),
          else: {:ok, %{result | items: items}}

      other ->
        other
    end
  end

  defp command(filters, names) do
    %{
      limit: @page,
      scope: if(filters["alcance"] == "red", do: :network, else: :mine),
      period: value(periods(), filters["cuando"]) || 7,
      kind: value(kinds(), filters["accion"]),
      result: value(results(), filters["resultado"]),
      area: filters["area"],
      agent: agent(filters["agente"]),
      keywords: String.split(filters["q"] || ""),
      names: names
    }
  end

  defp agent(nil), do: nil
  defp agent(@unidentified), do: :unidentified
  defp agent(name), do: name

  defp value(options, key),
    do: Enum.find_value(options, fn {k, value, _} -> k == key && value end)

  defp label(options, key),
    do: Enum.find_value(options, key, fn {k, _, label} -> k == key && label end)

  defp areas(socket) do
    case Net.run(socket, :area_read, &ListAreas.run/3, %{depth: 5}) do
      {:ok, areas} -> flatten(areas)
      _ -> []
    end
  end

  defp flatten(areas),
    do: Enum.flat_map(areas, &[&1.id | flatten(Map.get(&1, :children) || [])])

  defp names(socket) do
    input = %{actor: socket.assigns.current_actor, network: socket.assigns.network}

    case ListDirectory.run(input) do
      {:ok, %{members: members}} -> Map.new(members, &{&1.actor_id, &1.name})
      _ -> %{}
    end
  end

  # How my own agents come in, by the id they were recorded with; other people's keys are theirs.
  defp how(socket) do
    %{current_actor: actor, network: network} = socket.assigns
    {:ok, keys} = ListApiKeys.run(%{actor: actor, network: network})
    {:ok, connections} = ListConnections.run(%{user_id: actor.id, network: network})

    Map.new(keys, &{&1.id, gettext("Key ak_%{prefix}_…", prefix: &1.prefix)})
    |> Map.merge(
      Map.new(connections, &{&1.id, gettext("Connection of %{client}", client: &1.client_name)})
    )
  end

  @impl true
  def handle_info({:network_changed, _}, socket),
    do: {:noreply, load(socket, max(length(socket.assigns.items), @page))}

  def handle_info(_message, socket), do: {:noreply, socket}

  # ── events ───────────────────────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("filter", %{"f" => params}, socket) do
    query =
      Map.reject(params, fn {key, v} ->
        key not in @filters or v in [nil, ""] or {key, v} == {"cuando", "7"}
      end)

    {:noreply, push_patch(socket, to: here(socket.assigns.network, query))}
  end

  def handle_event("scope", %{"alcance" => scope}, socket) do
    query =
      if scope == "red",
        do: Map.put(socket.assigns.filters, "alcance", "red"),
        else: Map.delete(socket.assigns.filters, "alcance")

    {:noreply, push_patch(socket, to: here(socket.assigns.network, query))}
  end

  def handle_event("toggle", %{"id" => id}, socket),
    do: {:noreply, assign(socket, open: if(socket.assigns.open != id, do: id))}

  def handle_event("more", _params, socket),
    do: {:noreply, load(socket, length(socket.assigns.items) + @page)}

  # ── addresses and words ──────────────────────────────────────────────────────────────────────

  defp here(network, query) when map_size(query) == 0, do: "/n/#{network}/activity"
  defp here(network, query), do: "/n/#{network}/activity?" <> URI.encode_query(query)

  defp chips(network, filters) do
    for key <- ~w(q agente accion resultado area cuando), value = filters[key] do
      %{label: chip_label(key, value), path: here(network, Map.delete(filters, key))}
    end
  end

  defp chip_label("q", words), do: gettext("“%{words}”", words: words)
  defp chip_label("agente", @unidentified), do: gettext("Unidentified")
  defp chip_label("agente", name), do: name
  defp chip_label("accion", kind), do: label(kinds(), kind)
  defp chip_label("resultado", result), do: label(results(), result)
  defp chip_label("area", area), do: area
  defp chip_label("cuando", days), do: label(periods(), days)

  defp who(%{via: nil}), do: gettext("Unidentified")
  defp who(%{via: via}), do: via

  defp owner(names, item), do: Map.get(names, item.actor, item.actor)

  defp verb(%{verb: :proposed, info: %{type: :change}}), do: gettext("proposed a change in")
  defp verb(%{verb: :proposed, info: %{type: :move}}), do: gettext("proposed moving")
  defp verb(%{verb: :proposed}), do: gettext("proposed")
  defp verb(%{verb: :asked}), do: gettext("asked")
  defp verb(%{verb: :published}), do: gettext("published")
  defp verb(%{verb: :disputed}), do: gettext("disputed")
  defp verb(%{verb: :approved}), do: gettext("approved")
  defp verb(%{verb: :rejected}), do: gettext("rejected")
  defp verb(%{verb: :resolved}), do: gettext("resolved the dispute over")
  defp verb(%{verb: :deposited}), do: gettext("deposited the document")
  defp verb(%{verb: :imported}), do: gettext("imported")
  defp verb(%{verb: :work_created}), do: gettext("created the work")
  defp verb(%{verb: :work_closed}), do: gettext("closed the work")
  defp verb(%{verb: :work_assigned}), do: gettext("assigned the work")
  defp verb(%{verb: :handoff_sent}), do: gettext("handed off to")
  defp verb(%{verb: :handoff_superseded}), do: gettext("replaced the handoff to")
  defp verb(%{verb: :handoff_replied}), do: gettext("replied to")

  # What the action was about. Another person's question has no text: only its area.
  defp object(_names, %{kind: :ask, object: nil, area: area}),
    do: {:muted, gettext("something about %{area}", area: area || gettext("the network"))}

  defp object(names, %{verb: verb, info: %{to: to}})
       when verb in [:handoff_sent, :handoff_replied, :handoff_superseded],
       do: {:plain, Map.get(names, to, to)}

  defp object(_names, %{object: nil}), do: {:plain, ""}
  defp object(_names, %{object: text}), do: {:plain, gettext("“%{text}”", text: text)}

  defp result_text(%{kind: :ask, result: :ok}), do: "✓ " <> gettext("answered")
  defp result_text(%{result: :ok}), do: "✓ " <> gettext("done")
  defp result_text(%{result: :gap}), do: "? " <> gettext("unanswered")
  defp result_text(%{result: :pending}), do: "○ " <> gettext("pending")
  defp result_text(%{verb: :handoff_superseded}), do: "– " <> gettext("replaced")
  defp result_text(%{result: :no}), do: "– " <> gettext("rejected")

  defp result_class(%{result: :ok}), do: "cj-active"
  defp result_class(%{result: :gap}), do: "cj-expired"
  defp result_class(%{result: :pending}), do: "cj-todo"
  defp result_class(%{verb: :handoff_superseded}), do: "cj-todo"
  defp result_class(%{result: :no}), do: "cj-error"

  defp detail(_me, %{kind: :ask, object: nil, actor: actor} = item) when not is_nil(actor),
    do:
      gettext(
        "The question is another person's: only its area and whether it %{answered} are shown.",
        answered: answered(item)
      )

  defp detail(_me, %{kind: :ask, result: :ok}),
    do: gettext("The network answered it with what it already knows.")

  defp detail(_me, %{kind: :ask, result: :gap}),
    do:
      gettext(
        "The network does not know: it was recorded as an unanswered question and reached whoever answers for the area."
      )

  defp detail(_me, %{verb: :proposed, result: :pending}),
    do: gettext("It waits for whoever answers for the area to review it.")

  defp detail(_me, %{verb: :proposed, result: :ok}),
    do: gettext("It was approved and is published.")

  defp detail(_me, %{verb: :proposed, result: :no}), do: gettext("It was rejected.")

  defp detail(_me, %{verb: :published}),
    do: gettext("It was published directly: the area does not ask for review.")

  defp detail(_me, %{verb: :disputed, result: :pending}),
    do: gettext("It waits for the decision of whoever answers for the area.")

  defp detail(_me, %{verb: :disputed}), do: gettext("The dispute is already resolved.")

  defp detail(_me, %{verb: verb, info: info}) when verb in [:rejected, :resolved],
    do:
      [gettext("Decided with permission to decide in this area."), reason(info)]
      |> Enum.reject(&(&1 == ""))
      |> Enum.join(" ")

  defp detail(_me, %{verb: :approved}),
    do: gettext("Decided with permission to decide in this area.")

  defp detail(_me, %{verb: :deposited, info: %{version: version}}),
    do: gettext("Version %{version}.", version: version)

  defp detail(_me, %{verb: :imported, result: :pending}),
    do: gettext("The import is still in progress.")

  defp detail(_me, %{verb: :imported, result: :no}), do: gettext("The import failed.")

  defp detail(_me, %{verb: :imported}), do: gettext("The import finished.")

  defp detail(_me, %{verb: :handoff_sent, result: :pending}),
    do: gettext("The handoff waits to be acknowledged.")

  defp detail(_me, %{verb: :handoff_sent}), do: gettext("It has been acknowledged.")

  defp detail(_me, %{verb: :handoff_superseded}),
    do: gettext("It was replaced by a later one before anyone acknowledged it.")

  defp detail(_me, _item), do: ""

  defp reason(%{reason: reason}) when is_binary(reason),
    do: gettext("Reason: %{reason}", reason: reason)

  defp reason(_info), do: ""

  defp answered(%{result: :ok}), do: gettext("was answered")
  defp answered(_item), do: gettext("was left unanswered")

  # Where to go from a row: a pending proposal or dispute waits in Decidir.
  defp link(network, item), do: if(link_path(network, item), do: item.link)

  defp link_path(network, %{link: {:claim, _}, result: :pending, kind: kind})
       when kind in [:propose, :dispute],
       do: "/n/#{network}/decide"

  defp link_path(network, %{link: {:claim, id}}), do: "/n/#{network}/claims/#{id}"
  defp link_path(network, %{link: {:document, id}}), do: "/n/#{network}/documents/#{id}"
  defp link_path(network, %{link: {:work, id}}), do: "/n/#{network}/work/#{id}"
  defp link_path(_network, _item), do: nil

  defp link_text(_network, %{link: {:claim, _}, result: :pending, kind: kind})
       when kind in [:propose, :dispute],
       do: gettext("See in Decide →")

  defp link_text(_network, %{link: {:claim, _}}), do: gettext("Open the claim →")
  defp link_text(_network, %{link: {:document, _}}), do: gettext("See the document →")
  defp link_text(_network, %{link: {:work, _}}), do: gettext("See the work →")

  defp when_text(at, now) do
    minutes = max(div(DateTime.diff(now, at), 60), 1)

    cond do
      minutes < 60 -> gettext("%{count} min ago", count: minutes)
      minutes < 1440 -> gettext("%{count} h ago", count: div(minutes, 60))
      true -> gettext("%{count} d ago", count: div(minutes, 1440))
    end
  end

  defp moment(at), do: Format.datetime(at) <> " UTC"

  defp privacy(%{"alcance" => "red"}),
    do:
      gettext(
        "Of other people's questions only the area and whether they were answered are seen, never the text. Proposals, disputes and decisions belong to the network."
      )

  defp privacy(_filters), do: gettext("Only you see what your agents ask.")

  defp scopes, do: [{"mis", gettext("My agents")}, {"red", gettext("The whole network")}]

  defp kinds do
    [
      {"ask", :ask, gettext("Asked")},
      {"propose", :propose, gettext("Proposed")},
      {"dispute", :dispute, pgettext("activity action", "Disputed")},
      {"decide", :decide, gettext("Decided")},
      {"doc", :doc, gettext("Deposited a document")},
      {"work", :work, gettext("Work and handoffs")}
    ]
  end

  defp results do
    [
      {"ok", :ok, gettext("Answered or approved")},
      {"gap", :gap, gettext("Unanswered")},
      {"pending", :pending, gettext("Waiting for a decision")},
      {"no", :no, gettext("Rejected")}
    ]
  end

  defp periods do
    [
      {"1", 1, gettext("Today")},
      {"7", 7, gettext("Last 7 days")},
      {"30", 30, gettext("Last 30 days")}
    ]
  end

  defp count_text(total),
    do: ngettext("%{shown} action", "%{shown} actions", total, shown: Format.number(total))

  # ── render ───────────────────────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    assigns = assign(assigns, now: DateTime.utc_now())

    ~H"""
    <Layouts.net flash={@flash} active={:activity} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("Activity")}
        intro={
          gettext(
            "What the agents have done in the network, what it could not answer and what it cost."
          )
        }
      >
        <:actions>
          <div role="group" aria-label={gettext("Whose")} class="cj-act-scope">
            <button
              :for={{key, text} <- scopes()}
              id={if key == "red", do: "scope-network", else: "scope-mine"}
              type="button"
              class="cj-w-seg"
              phx-click="scope"
              phx-value-alcance={key}
              aria-pressed={to_string((@filters["alcance"] || "mis") == key)}
            >
              {text}
            </button>
          </div>
        </:actions>
      </Cajetin.page_header>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <form id="activity-filters" class="cj-list-filters" phx-change="filter" phx-submit="filter">
        <input type="hidden" name="f[alcance]" value={@filters["alcance"]} />
        <Cajetin.search_box
          id="f-q"
          name="f[q]"
          label={gettext("Search the activity")}
          value={@filters["q"]}
          placeholder={gettext("Search a question, claim or agent")}
        />
        <Cajetin.filter_bar>
          <.choice name="agente" label={gettext("Agent")} any={gettext("Any")}>
            <option
              :if={@unidentified}
              value={unidentified()}
              selected={@filters["agente"] == unidentified()}
            >
              {gettext("Unidentified")}
            </option>
            <option :for={a <- @agents} value={a} selected={@filters["agente"] == a}>{a}</option>
          </.choice>
          <.choice name="accion" label={gettext("What it did")} any={gettext("Everything")}>
            <option :for={{key, _, text} <- kinds()} value={key} selected={@filters["accion"] == key}>
              {text}
            </option>
          </.choice>
          <.choice name="resultado" label={gettext("Result")} any={gettext("Any")}>
            <option
              :for={{key, _, text} <- results()}
              value={key}
              selected={@filters["resultado"] == key}
            >
              {text}
            </option>
          </.choice>
          <.choice name="area" label={gettext("Area")} any={gettext("All areas")}>
            <option :for={a <- @areas} value={a} selected={@filters["area"] == a}>{a}</option>
          </.choice>
          <.choice name="cuando" label={gettext("When")}>
            <option
              :for={{key, _, text} <- periods()}
              value={key}
              selected={(@filters["cuando"] || "7") == key}
            >
              {text}
            </option>
          </.choice>
        </Cajetin.filter_bar>
      </form>

      <div class="cj-strip" id="activity-tiles">
        <Cajetin.strip_cell label={gettext("Actions")}>
          <span id="tile-actions" class="cj-act-big">{Cajetin.number(@tiles[:actions] || 0)}</span>
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Questions")}>
          <span id="tile-asks" class="cj-act-big">{Cajetin.number(@tiles[:asks] || 0)}</span>
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Unanswered")}>
          <span id="tile-gaps" class="cj-act-big">
            <.link patch={here(@network, Map.put(@filters, "resultado", "gap"))}>
              {Cajetin.number(@tiles[:gaps] || 0)}
            </.link>
          </span>
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Proposals")}>
          <span id="tile-proposals" class="cj-act-big">{Cajetin.number(@tiles[:proposals] || 0)}</span>
        </Cajetin.strip_cell>
        <Cajetin.strip_cell :if={@tiles[:cost]} label={gettext("Cost")}>
          <span id="tile-cost" class="cj-act-big">{Costs.money(@tiles[:cost], 4)}</span>
        </Cajetin.strip_cell>
      </div>

      <Cajetin.count_line
        id="activity-count"
        text={count_text(@total)}
        chips={chips(@network, @filters)}
        clear_path={here(@network, Map.take(@filters, ["alcance"]))}
      >
        <:extra>
          <span :if={@truncated} class="cj-small">
            {gettext("There are more than are read at once: the most recent are counted.")}
          </span>
        </:extra>
      </Cajetin.count_line>

      <Cajetin.empty :if={@items == [] && map_size(@filters) == 0}>
        <p><strong>{gettext("There is no agent activity yet.")}</strong></p>
        <p>
          {gettext(
            "When a connected agent asks, proposes or deposits something, it will appear here."
          )}
        </p>
      </Cajetin.empty>
      <Cajetin.empty :if={@items == [] && map_size(@filters) > 0}>
        <p><strong>{gettext("There is no activity with those filters.")}</strong></p>
        <p>{gettext("Widen the period or clear filters.")}</p>
      </Cajetin.empty>

      <div :if={@items != []} class="cj-card" id="activity-list">
        <div class="cj-act-row cj-act-headrow cj-label" aria-hidden="true">
          <span>{gettext("When")}</span><span>{gettext("What happened")}</span><span>{gettext("Area")}</span><span>{gettext(
            "Result"
          )}</span>
        </div>
        <Cajetin.list_row
          :for={i <- @items}
          id={i.id}
          open={@open == i.id}
          data-activity={i.id}
        >
          <:summary>
            <span class="cj-act-row">
              <span class="cj-label">{when_text(i.at, @now)}</span>
              <span>
                <strong>{who(i)}</strong> {verb(i)}
                <span class={elem(object(@names, i), 0) == :muted && "cj-muted"}>{elem(
                  object(@names, i),
                  1
                )}</span>
                <span class="cj-w-sub">{gettext("of %{name}", name: owner(@names, i))}</span>
              </span>
              <span>{i.area || "—"}</span>
              <span>
                <span class={["cj-mark", result_class(i)]}>{result_text(i)}</span>
              </span>
            </span>
          </:summary>
          <div class="cj-act-detail">
            <div>
              <span class="cj-label">{gettext("Detail")}</span><br />
              {detail(@member.id, i)}
            </div>
            <div class="cj-small">
              <span class="cj-label">{gettext("Came in with")}</span> {Map.get(@how, i.via_id, "—")}<br />
              <span :if={i.cost}><span class="cj-label">{gettext("Cost")}</span> {Costs.money(
                i.cost,
                4
              )}<br /></span>
              <span class="cj-label">{gettext("Exact time")}</span> {moment(i.at)}
            </div>
          </div>
          <div :if={link(@network, i)} class="cj-actions">
            <.link navigate={link_path(@network, i)} class="font-bold">{link_text(@network, i)}</.link>
          </div>
        </Cajetin.list_row>
      </div>

      <Cajetin.more_button
        :if={@items != []}
        id="activity-more"
        shown={length(@items)}
        total={@total}
        more={@cursor != nil}
      />

      <p class="cj-small">{privacy(@filters)}</p>
    </Layouts.net>
    """
  end

  defp unidentified, do: @unidentified

  attr :name, :string, required: true
  attr :label, :string, required: true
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
end
