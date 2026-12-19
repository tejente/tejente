defmodule TejenteWeb.ClaimsLive do
  @moduledoc """
  Todas las fichas (VF3, mock-up Fichas): every claim the member can see, with keywords, filters in the
  address, four orders, rows that open in place and pages of 20. `list_claims` serves it.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Search.Application.ListClaims
  alias Tejente.Knowledge.Subscriptions.Application.{ListAreas, ListSubscriptions, Subscribe}
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias TejenteWeb.{Cajetin, Format, Net}

  @page 20
  @filters ~w(q area estado caducidad autor tipo orden)
  @standing [:active, :suspect, :disputed, :expired]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("All claims"),
       areas: areas(socket),
       names: names(socket),
       claims: [],
       filters: %{}
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = params |> Map.take(@filters) |> Map.reject(fn {_, v} -> v in [nil, ""] end)

    {:noreply, socket |> assign(filters: filters, open: nil, error: nil) |> load(@page)}
  end

  defp load(socket, want) do
    result = pages(socket, command(socket.assigns.filters), want)

    assign(socket,
      claims: result.claims,
      total: result.total,
      cursor: result.next_cursor,
      followed: followed(socket),
      now: DateTime.utc_now()
    )
  end

  defp pages(socket, cmd, want, shown \\ []) do
    case Net.run(socket, :claim_read, &ListClaims.run/3, cmd) do
      {:ok, result} ->
        claims = shown ++ result.claims

        if result.next_cursor && length(claims) < want,
          do: pages(socket, Map.put(cmd, :cursor, result.next_cursor), want, claims),
          else: %{result | claims: claims}

      _ ->
        %{claims: shown, total: length(shown), next_cursor: nil}
    end
  end

  defp command(filters) do
    %{
      limit: @page,
      states: states(value(options(:states), filters["estado"])),
      area: filters["area"],
      author: filters["autor"],
      expiry: value(options(:expiries), filters["caducidad"]),
      claim_type: value(options(:types), filters["tipo"]),
      keywords: String.split(filters["q"] || ""),
      search_source: true,
      sort: value(options(:sorts), filters["orden"]) || :recent,
      with_usage: true
    }
  end

  defp states(nil), do: @standing
  defp states(state), do: [state]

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

  # What I follow, claim by claim.
  defp followed(socket) do
    case Net.run(socket, :claim_subscribe, &ListSubscriptions.run/3, %{}) do
      {:ok, %{subscriptions: mine}} ->
        for %{id: id, target: %{claim: claim}} <- mine, into: %{}, do: {claim, id}

      _ ->
        %{}
    end
  end

  @impl true
  def handle_info({:network_changed, _}, socket),
    do: {:noreply, load(socket, max(length(socket.assigns.claims), @page))}

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("filter", %{"f" => params}, socket) do
    query =
      Map.reject(params, fn {key, v} -> key not in @filters or v in [nil, "", "recientes"] end)

    {:noreply, push_patch(socket, to: here(socket.assigns.network, query))}
  end

  def handle_event("toggle", %{"id" => id}, socket),
    do: {:noreply, assign(socket, open: if(socket.assigns.open != id, do: id))}

  def handle_event("more", _params, socket),
    do: {:noreply, load(socket, length(socket.assigns.claims) + @page)}

  def handle_event("follow", %{"id" => id}, socket) do
    cmd =
      case socket.assigns.followed[id] do
        nil -> %{target: %{claim: id}}
        subscription -> %{cancel: subscription}
      end

    case Net.write(socket, :claim_subscribe, &Subscribe.run/3, cmd) do
      {:ok, _} -> {:noreply, assign(socket, followed: followed(socket), error: nil)}
      {:error, error} -> {:noreply, assign(socket, error: Net.message(error))}
    end
  end

  # ------------------------------------------------------------------ addresses and words

  defp here(network, query) when map_size(query) == 0, do: "/n/#{network}/claims"
  defp here(network, query), do: "/n/#{network}/claims?" <> URI.encode_query(query)

  defp chips(network, filters, names) do
    for key <- ~w(q area estado caducidad autor tipo), value = filters[key] do
      %{
        label: chip_label(key, value, names),
        path: here(network, Map.delete(filters, key))
      }
    end
  end

  defp chip_label("q", words, _), do: gettext("“%{words}”", words: words)
  defp chip_label("area", area, _), do: area
  defp chip_label("estado", state, _), do: label(options(:states), state)
  defp chip_label("caducidad", expiry, _), do: label(options(:expiries), expiry)

  defp chip_label("autor", author, names),
    do: gettext("By %{name}", name: Map.get(names, author, author))

  defp chip_label("tipo", type, _), do: label(options(:types), type)

  defp type_word(type),
    do:
      Enum.find_value(options(:types), to_string(type), fn {_, v, label} -> v == type && label end)

  defp until(%{valid_until: nil}, _now), do: gettext("No expiry")

  defp until(%{valid_until: at}, now) do
    if DateTime.compare(at, now) == :lt,
      do: gettext("Expired on %{date}", date: Format.date(at)),
      else: Format.date(at)
  end

  defp usage(0), do: gettext("It has not answered any question this year yet.")

  defp usage(n),
    do:
      ngettext(
        "It has answered %{count} question this year.",
        "It has answered %{count} questions this year.",
        n
      )

  defp count_text(total) do
    ngettext("%{shown} claim", "%{shown} claims", total, shown: Format.number(total))
  end

  # The words of each option are written on each call: the language is the one of the process.
  defp options(:states) do
    [
      {"activa", :active, gettext("Active")},
      {"sospechosa", :suspect, gettext("Suspect")},
      {"disputa", :disputed, gettext("In dispute")},
      {"caducada", :expired, gettext("Expired")}
    ]
  end

  defp options(:expiries) do
    [
      {"30", :in_30d, gettext("Expires in 30 days")},
      {"90", :in_90d, gettext("Expires in 90 days")},
      {"pasada", :expired, gettext("Already expired")},
      {"nunca", :none, gettext("No expiry")}
    ]
  end

  defp options(:types) do
    [
      {"regla", :rule, gettext("Rule")},
      {"hecho", :fact, gettext("Fact")},
      {"decision", :decision, gettext("Decision")},
      {"procedimiento", :procedure, gettext("Procedure")},
      {"definicion", :definition, gettext("Definition")},
      {"puntero", :pointer, gettext("Pointer")}
    ]
  end

  defp options(:sorts) do
    [
      {"recientes", :recent, gettext("Recently changed")},
      {"caducan", :expiry, gettext("Expiring first")},
      {"usadas", :used, gettext("Most consulted")},
      {"texto", :text, gettext("Text, A to Z")}
    ]
  end

  # ------------------------------------------------------------------ render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:explore} {net_assigns(assigns)}>
      <.link navigate={"/n/#{@network}/explore"}>← {gettext("Explore")}</.link>
      <Cajetin.page_header
        title={gettext("All claims")}
        intro={
          gettext(
            "What the network knows, claim by claim. Search by exact words; to ask in your own words, use Explore."
          )
        }
      />
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <form id="claims-filters" class="cj-list-filters" phx-change="filter" phx-submit="filter">
        <Cajetin.search_box
          id="f-q"
          name="f[q]"
          label={gettext("Search claims by words")}
          value={@filters["q"]}
          placeholder={gettext("Words of the claim, its source or its tags")}
        />
        <Cajetin.filter_bar>
          <.choice name="area" label={gettext("Area")} any={gettext("All areas")}>
            <option :for={a <- @areas} value={a} selected={@filters["area"] == a}>{a}</option>
          </.choice>
          <.choice name="estado" label={gettext("State")} any={gettext("All")}>
            <option
              :for={{key, _, label} <- options(:states)}
              value={key}
              selected={@filters["estado"] == key}
            >
              {label}
            </option>
          </.choice>
          <.choice name="caducidad" label={gettext("Expiry")} any={gettext("Any")}>
            <option
              :for={{key, _, label} <- options(:expiries)}
              value={key}
              selected={@filters["caducidad"] == key}
            >
              {label}
            </option>
          </.choice>
          <.choice name="autor" label={gettext("Author")} any={gettext("Any")}>
            <option
              :for={{id, name} <- Enum.sort_by(@names, &elem(&1, 1))}
              value={id}
              selected={@filters["autor"] == id}
            >
              {name}
            </option>
          </.choice>
          <.choice name="tipo" label={gettext("Type")} any={gettext("All")}>
            <option
              :for={{key, _, label} <- options(:types)}
              value={key}
              selected={@filters["tipo"] == key}
            >
              {label}
            </option>
          </.choice>
          <.choice name="orden" label={gettext("Sort")}>
            <option
              :for={{key, _, label} <- options(:sorts)}
              value={key}
              selected={@filters["orden"] == key}
            >
              {label}
            </option>
          </.choice>
        </Cajetin.filter_bar>
      </form>

      <Cajetin.count_line
        id="claims-count"
        text={count_text(@total)}
        chips={chips(@network, @filters, @names)}
        clear_path={here(@network, Map.take(@filters, ["orden"]))}
      />

      <Cajetin.empty :if={@claims == []}>
        <p><strong>{gettext("No claim has those words.")}</strong></p>
        <p>
          <Cajetin.sentence text={
            gettext("Try fewer words, clear filters or %{link}.", link: "%{link}")
          }>
            <:part name="link">
              <.link navigate={"/n/#{@network}/explore"}>
                {gettext("ask it in your own words in Explore")}
              </.link>
            </:part>
          </Cajetin.sentence>
        </p>
      </Cajetin.empty>

      <div :if={@claims != []} class="cj-card">
        <Cajetin.list_row
          :for={c <- @claims}
          id={c.id}
          dom_id={"row-#{c.id}"}
          open={@open == c.id}
          data-claim-row={c.id}
        >
          <:summary>
            <span class="cj-claim-row">
              <span>
                <span class="cj-pending-text">{c.text}</span>
                <span class="cj-w-sub">
                  {gettext("%{type} · owned by %{owner} · by %{author}",
                    type: type_word(c.type),
                    owner: Layouts.role_label([c.owner]),
                    author: Map.get(@names, c.author, c.author)
                  )}
                </span>
              </span>
              <span><Cajetin.state_mark state={c.state} /></span>
              <span>{c.area}</span>
              <span>{until(c, @now)}</span>
            </span>
          </:summary>
          <div class="cj-strip">
            <div class={["cj-cell", Cajetin.state_class(c.state)]}>
              <div class="cj-label">{gettext("State")}</div>
              <div class="font-bold"><Cajetin.state_mark state={c.state} /></div>
            </div>
            <Cajetin.strip_cell label={gettext("Owner")} grow={2}>
              {Layouts.role_label([c.owner])}
            </Cajetin.strip_cell>
            <Cajetin.strip_cell label={gettext("Source")} grow={2}>
              {c.source.location}
            </Cajetin.strip_cell>
            <Cajetin.strip_cell label={gettext("Expires")}>{until(c, @now)}</Cajetin.strip_cell>
          </div>
          <div class="cj-actions">
            <span :for={tag <- c.tags} class="cj-chip">{tag}</span>
            <span class="cj-small">{usage(c.answered)}</span>
          </div>
          <div class="cj-actions">
            <Cajetin.button navigate={"/n/#{@network}/claims/#{c.id}"}>{gettext("Open claim →")}</Cajetin.button>
            <button
              :if={!@read_only}
              type="button"
              id={"follow-#{c.id}"}
              class="cj-btn cj-btn-ghost"
              phx-click="follow"
              phx-value-id={c.id}
            >
              {if @followed[c.id], do: gettext("Following ✓"), else: gettext("Follow")}
            </button>
            <.link :if={!@read_only} navigate={"/n/#{@network}/claims/#{c.id}"}>{gettext("Dispute")}</.link>
          </div>
        </Cajetin.list_row>
      </div>

      <Cajetin.more_button
        :if={@claims != []}
        id="claims-more"
        shown={length(@claims)}
        total={@total}
        more={@cursor != nil}
      />
    </Layouts.net>
    """
  end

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
