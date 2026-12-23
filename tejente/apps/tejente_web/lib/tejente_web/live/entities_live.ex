defmodule TejenteWeb.EntitiesLive do
  @moduledoc """
  Entities (SPRINT-023, EN25–EN30, plan `2026-12-17-entities.md`): the panel of the light things knowledge
  hangs on (clients, projects, systems, people, documents) as a tree area → type → entities, with a search
  box, the card of each entity with what hangs on it, and the forms to create and edit it for whoever writes.
  The owner of an area declares and retires its types here; only the administrator of the network declares a
  system trusted; the owner of the area or the administrator deletes an entity, with a reason, and the screen
  says what was deleted and what was unlinked.

  Routes: `/entities` (the tree, or the results of `?q=`), `/entities/new`, `/entities/:id` and
  `/entities/:id/edit`. A deleted entity answers with its tombstone, which has no data of the entity.

  Nothing is decided here: the use cases answer, and the screen shows what they answer. What a person does
  not see is not there: the catalog, the search and the card are filtered by who asks. It follows the network
  (`:network_changed`) like the rest of the panel.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Entities.Application.{
    Catalog,
    Create,
    DeclareType,
    Delete,
    Get,
    RetireType,
    Search,
    Update
  }

  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias TejenteWeb.{Cajetin, Format, Net}

  @kinds ~w(generic system person document)a
  @person_kinds ~w(external member)a
  @document_kinds ~w(external custody)a
  @empty_form %{
    "area" => "",
    "type" => "",
    "name" => "",
    "aliases" => "",
    "external_id" => "",
    "webhook_url" => "",
    "trusted" => "false",
    "person_kind" => "external",
    "member_id" => "",
    "document_kind" => "external",
    "document_id" => "",
    "reason" => ""
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("Entities"),
       error: nil,
       catalog: [],
       open: MapSet.new(),
       pages: %{},
       q: "",
       results: nil,
       entity: nil,
       tombstone: nil,
       form: @empty_form,
       errors: %{},
       deleting: false,
       type_form: %{"area" => "", "name" => "", "kind" => "generic", "description" => ""},
       names: %{},
       can_write: Net.can?(socket, :entity_write),
       # a session has no key to cap it: whoever administers the network declares a system trusted (EN7)
       trust?: socket.assigns.admin
     )
     |> people()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> reset()
     |> load_catalog()
     |> enter(socket.assigns.live_action, params)}
  end

  @impl true
  def handle_info({:network_changed, _}, socket) do
    {:noreply, socket |> load_catalog() |> reload_open() |> reload_entity()}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp reset(socket),
    do: assign(socket, error: nil, entity: nil, tombstone: nil, deleting: false, errors: %{})

  defp enter(socket, :index, params) do
    q = String.trim(params["q"] || "")
    assign(socket, q: q, results: nil) |> search(q)
  end

  defp enter(socket, :new, params) do
    area = params["area"] || first_area(socket)
    form = %{@empty_form | "area" => area, "type" => params["type"] || ""}
    assign(socket, form: first_type(socket, form))
  end

  defp enter(socket, :show, %{"id" => id}), do: load_entity(socket, id)

  defp enter(socket, :edit, %{"id" => id}) do
    socket = load_entity(socket, id)

    case socket.assigns.entity do
      nil -> socket
      entity -> assign(socket, form: from_entity(entity))
    end
  end

  # ── reads ───────────────────────────────────────────────────────────────────────────────────

  defp load_catalog(socket) do
    case Net.run(socket, :entity_read, &Catalog.run/3, %{}) do
      {:ok, catalog} -> assign(socket, catalog: catalog)
      {:error, error} -> assign(socket, catalog: [], error: Net.message(error))
    end
  end

  defp search(socket, ""), do: socket

  defp search(socket, q) do
    case Net.run(socket, :entity_read, &Search.run/3, %{text: q, limit: 20}) do
      {:ok, found} ->
        assign(socket, results: found)

      {:error, error} ->
        assign(socket, results: %{entities: [], total: 0}, error: Net.message(error))
    end
  end

  defp load_entity(socket, id) do
    case Net.run(socket, :entity_read, &Get.run/3, %{id: id}) do
      {:ok, entity} ->
        assign(socket, entity: entity, page_title: entity.name)

      {:error, %{code: :gone, details: %{tombstone: tombstone}}} ->
        assign(socket, tombstone: tombstone, page_title: gettext("Deleted entity"))

      {:error, error} ->
        socket
        |> put_flash(:error, Net.message(error))
        |> push_navigate(to: ~p"/n/#{socket.assigns.network}/entities")
    end
  end

  defp reload_entity(%{assigns: %{entity: %{id: id}}} = socket), do: load_entity(socket, id)
  defp reload_entity(socket), do: socket

  # The types a person has open show their entities from the first page again.
  defp reload_open(socket) do
    Enum.reduce(socket.assigns.open, assign(socket, pages: %{}), fn
      "type:" <> key, socket -> load_type(socket, key, nil)
      _area, socket -> socket
    end)
  end

  defp load_type(socket, key, cursor) do
    [area, type] = String.split(key, "/", parts: 2)
    cmd = %{area: area, type: type, limit: 20}
    cmd = if cursor, do: Map.put(cmd, :cursor, cursor), else: cmd

    case Net.run(socket, :entity_read, &Search.run/3, cmd) do
      {:ok, found} ->
        before = if cursor, do: socket.assigns.pages[key].entities, else: []
        page = %{found | entities: before ++ found.entities}
        assign(socket, pages: Map.put(socket.assigns.pages, key, page))

      {:error, error} ->
        assign(socket, error: Net.message(error))
    end
  end

  defp people(socket) do
    input = %{actor: socket.assigns.current_actor, network: socket.assigns.network}

    case ListDirectory.run(input) do
      {:ok, %{members: members}} ->
        assign(socket, names: Map.new(members, &{&1.actor_id, &1.name}))

      _ ->
        socket
    end
  end

  defp who(names, id), do: Map.get(names, id, id)

  # ── events ──────────────────────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    network = socket.assigns.network

    path =
      case String.trim(q) do
        "" -> ~p"/n/#{network}/entities"
        text -> ~p"/n/#{network}/entities?#{[q: text]}"
      end

    {:noreply, push_patch(socket, to: path)}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    open = socket.assigns.open

    if MapSet.member?(open, id) do
      {:noreply, assign(socket, open: MapSet.delete(open, id))}
    else
      socket = assign(socket, open: MapSet.put(open, id))

      case id do
        "type:" <> key -> {:noreply, load_type(socket, key, nil)}
        _area -> {:noreply, socket}
      end
    end
  end

  def handle_event("more", %{"id" => key}, socket) do
    case socket.assigns.pages[key] do
      %{next_cursor: cursor} when not is_nil(cursor) -> {:noreply, load_type(socket, key, cursor)}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("change", %{"e" => form}, socket),
    do: {:noreply, assign(socket, form: first_type(socket, Map.merge(socket.assigns.form, form)))}

  def handle_event("create", %{"e" => form}, socket) do
    socket = assign(socket, form: Map.merge(socket.assigns.form, form), errors: %{}, error: nil)

    cmd =
      form_cmd(socket, socket.assigns.form, :create) |> Map.merge(area_type(socket.assigns.form))

    case write(socket, &Create.run(&1, &2, &3, %{trust: socket.assigns.trust?}), cmd) do
      {:ok, %{entity_id: id}} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Entity created."))
         |> push_navigate(to: ~p"/n/#{socket.assigns.network}/entities/#{id}")}

      {:error, error} ->
        {:noreply, fail(socket, error)}
    end
  end

  def handle_event("save", %{"e" => form}, socket) do
    socket = assign(socket, form: Map.merge(socket.assigns.form, form), errors: %{}, error: nil)
    id = socket.assigns.entity.id
    cmd = form_cmd(socket, socket.assigns.form, :update) |> Map.put(:id, id)

    case write(socket, &Update.run(&1, &2, &3, %{trust: socket.assigns.trust?}), cmd) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Entity saved."))
         |> push_navigate(to: ~p"/n/#{socket.assigns.network}/entities/#{id}")}

      {:error, error} ->
        {:noreply, fail(socket, error)}
    end
  end

  def handle_event("start_delete", _params, socket),
    do: {:noreply, assign(socket, deleting: true)}

  def handle_event("cancel_delete", _params, socket),
    do: {:noreply, assign(socket, deleting: false)}

  def handle_event("delete", %{"reason" => reason} = params, socket) do
    cmd = %{id: socket.assigns.entity.id, reason: String.trim(reason)}
    opts = %{admin: socket.assigns.admin}

    if params["confirm"] != "true" do
      {:noreply,
       assign(socket, errors: %{"confirm" => gettext("Confirm that it cannot be undone.")})}
    else
      case write(socket, &Delete.run(&1, &2, &3, opts), cmd) do
        {:ok, result} ->
          {:noreply,
           socket
           |> put_flash(:info, deleted_text(result))
           |> push_navigate(to: ~p"/n/#{socket.assigns.network}/entities")}

        {:error, %{code: :invalid_input}} ->
          {:noreply, assign(socket, errors: %{"reason" => gettext("Write why it is deleted.")})}

        {:error, error} ->
          {:noreply, fail(socket, error)}
      end
    end
  end

  def handle_event("declare_type", %{"t" => form}, socket) do
    cmd = %{
      area: form["area"],
      name: String.trim(form["name"] || ""),
      kind: kind(form["kind"]),
      description: String.trim(form["description"] || "")
    }

    case write(socket, &DeclareType.run/3, cmd) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(
           type_form: %{
             "area" => form["area"],
             "name" => "",
             "kind" => "generic",
             "description" => ""
           },
           error: nil
         )
         |> put_flash(:info, gettext("Type declared."))
         |> load_catalog()}

      {:error, error} ->
        {:noreply, assign(socket, type_form: form, error: message(error))}
    end
  end

  def handle_event("type_change", %{"t" => form}, socket),
    do: {:noreply, assign(socket, type_form: form)}

  def handle_event("retire_type", %{"area" => area, "name" => name}, socket) do
    case write(socket, &RetireType.run/3, %{area: area, name: name}) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(error: nil)
         |> put_flash(:info, gettext("Type retired."))
         |> load_catalog()}

      {:error, error} ->
        {:noreply, assign(socket, error: message(error))}
    end
  end

  # What the screen collects goes as it is; the use case decides and its refusals are shown.
  defp write(socket, use_case, cmd), do: Net.write(socket, :entity_write, use_case, cmd)

  defp fail(socket, %{code: :forbidden_data} = error),
    do: assign(socket, errors: %{"name" => message(error)})

  defp fail(socket, %{code: :duplicate_external_id} = error),
    do: assign(socket, errors: %{"external_id" => message(error)})

  defp fail(socket, error), do: assign(socket, error: message(error))

  defp message(error), do: Net.message(error)

  defp deleted_text(%{deleted: deleted, unlinked: unlinked}) do
    gettext(
      "Entity deleted. %{deleted} of its claims were deleted; %{unlinked} things that hung on it were unlinked and kept.",
      deleted: length(deleted.claims),
      unlinked: length(unlinked.claims) + length(unlinked.works) + length(unlinked.gaps)
    )
  end

  defp kind(value), do: Enum.find(@kinds, :generic, &(Atom.to_string(&1) == value))

  # ── the form ────────────────────────────────────────────────────────────────────────────────

  defp from_entity(e) do
    @empty_form
    |> Map.merge(%{
      "area" => e.area,
      "type" => e.type,
      "name" => e.name,
      "aliases" => Enum.join(e.aliases, ", "),
      "external_id" => e.external_id || "",
      "webhook_url" => e[:webhook_url] || "",
      "trusted" => to_string(e[:trusted] == true),
      "person_kind" => to_string(e[:person_kind] || "external"),
      "member_id" => e[:member_id] || "",
      "document_kind" => to_string(e[:document_kind] || "external"),
      "document_id" => e[:document_id] || ""
    })
  end

  defp area_type(form), do: %{area: form["area"], type: form["type"]}

  # The first type of the area when the one chosen is not one of its types (the area changed).
  defp first_type(socket, form) do
    types = types_of(socket.assigns.catalog, form["area"])

    if Enum.any?(types, &(&1.name == form["type"])),
      do: form,
      else: %{form | "type" => (List.first(types) || %{name: ""}).name}
  end

  defp first_area(socket) do
    case socket.assigns.catalog do
      [%{area: area} | _] -> area
      [] -> ""
    end
  end

  defp types_of(catalog, area) do
    case Enum.find(catalog, &(&1.area == area)) do
      nil -> []
      %{types: types} -> types
    end
  end

  defp kind_of(catalog, form) do
    case Enum.find(types_of(catalog, form["area"]), &(&1.name == form["type"])) do
      nil -> :generic
      type -> type.kind
    end
  end

  # On create what is blank is left out; on update a blank identifier clears it, as the use case says.
  defp form_cmd(socket, form, mode) do
    external = String.trim(form["external_id"] || "")
    reason = String.trim(form["reason"] || "")

    %{name: String.trim(form["name"] || ""), aliases: aliases(form["aliases"])}
    |> Map.merge(if mode == :update or external != "", do: %{external_id: external}, else: %{})
    |> Map.merge(if reason != "", do: %{reason: reason}, else: %{})
    |> Map.merge(kind_cmd(kind_of(socket.assigns.catalog, form), form, socket.assigns.trust?))
  end

  defp kind_cmd(:system, form, true),
    do: %{webhook_url: String.trim(form["webhook_url"] || ""), trusted: form["trusted"] == "true"}

  defp kind_cmd(:person, form, _trust) do
    base = %{
      person_kind:
        Enum.find(@person_kinds, :external, &(Atom.to_string(&1) == form["person_kind"]))
    }

    if form["person_kind"] == "member",
      do: Map.put(base, :member_id, form["member_id"]),
      else: base
  end

  defp kind_cmd(:document, form, _trust) do
    base = %{
      document_kind:
        Enum.find(@document_kinds, :external, &(Atom.to_string(&1) == form["document_kind"]))
    }

    if form["document_kind"] == "custody",
      do: Map.put(base, :document_id, form["document_id"]),
      else: base
  end

  defp kind_cmd(_kind, _form, _trust), do: %{}

  defp aliases(text) do
    (text || "")
    |> String.split([",", "\n"], trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  # ── what the person may do ──────────────────────────────────────────────────────────────────

  defp owner?(assigns, area), do: area in assigns.me.decides

  defp can_delete?(assigns, area),
    do: assigns.can_write and (assigns.admin or owner?(assigns, area))

  # ── view helpers ────────────────────────────────────────────────────────────────────────────

  defp kind_label(:generic), do: pgettext("entity kind", "generic")
  defp kind_label(:system), do: pgettext("entity kind", "system")
  defp kind_label(:person), do: pgettext("entity kind", "person")
  defp kind_label(:document), do: pgettext("entity kind", "document")
  defp kind_label(other), do: to_string(other)

  defp history_label(:created), do: pgettext("entity history", "created")
  defp history_label(:edited), do: pgettext("entity history", "edited")
  defp history_label(:linked), do: pgettext("entity history", "linked")
  defp history_label(:unlinked), do: pgettext("entity history", "unlinked")
  defp history_label(:merged), do: pgettext("entity history", "merged")
  defp history_label(:merged_into), do: pgettext("entity history", "merged into another")
  defp history_label(other), do: to_string(other)

  defp datetime(nil), do: ""
  defp datetime(at), do: Format.datetime(at)

  defp excerpt(text) do
    text = to_string(text)
    if String.length(text) > 140, do: String.slice(text, 0, 140) <> "…", else: text
  end

  defp total_entities(%{types: types}), do: Enum.sum_by(types, & &1.entities)

  # ── render ──────────────────────────────────────────────────────────────────────────────────

  @impl true
  def render(%{live_action: :index} = assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:entities} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("Entities")}
        intro={
          gettext(
            "The clients, projects, systems, people and documents that knowledge hangs on, by area and type. Here you look them up and supervise; only what identifies them is kept."
          )
        }
      >
        <:actions>
          <Cajetin.button
            :if={@can_write and @catalog != []}
            id="entity-new"
            navigate={~p"/n/#{@network}/entities/new"}
          >
            {gettext("New entity")}
          </Cajetin.button>
        </:actions>
      </Cajetin.page_header>

      <Cajetin.notice :if={@error} kind={:warn}>! {@error}</Cajetin.notice>

      <form id="entity-search" phx-change="search" phx-submit="search" role="search">
        <Cajetin.search_box
          id="entity-q"
          name="q"
          label={gettext("Search entities")}
          value={@q}
          placeholder={gettext("Name, alias or identifier")}
        />
      </form>

      <section :if={@results} id="entity-results" aria-labelledby="entity-results-title">
        <div class="cj-section-head mt-8 mb-3">
          <h2 id="entity-results-title">{gettext("Results")}</h2>
        </div>
        <Cajetin.empty :if={@results.entities == []}>
          <span id="entity-results-empty">{gettext("No entity matches.")}</span>
        </Cajetin.empty>
        <ul :if={@results.entities != []} class="cj-ent-list">
          <li :for={e <- @results.entities} data-entity={e.id}>
            <.entity_link entity={e} network={@network} />
          </li>
        </ul>
        <p :if={@results.entities != []} class="cj-small">
          {gettext("Showing %{shown} of %{total}",
            shown: Format.number(length(@results.entities)),
            total: Format.number(@results.total)
          )}
        </p>
      </section>

      <section :if={!@results} id="entity-tree" aria-labelledby="entity-tree-title">
        <div class="cj-section-head mt-8 mb-3">
          <h2 id="entity-tree-title">{gettext("By area and type")}</h2>
        </div>
        <Cajetin.empty :if={@catalog == []}>
          <span id="entity-empty">
            {gettext(
              "No type of entity is declared yet in the areas you see. The owner of an area declares them."
            )}
          </span>
        </Cajetin.empty>
        <div :if={@catalog != []} class="cj-ent-tree">
          <Cajetin.list_row
            :for={a <- @catalog}
            id={"area:" <> a.area}
            dom_id={"area-#{a.area}"}
            open={MapSet.member?(@open, "area:" <> a.area)}
            data-area={a.area}
          >
            <:summary>
              <span class="cj-ent-head">
                <strong>{a.area}</strong>
                <span class="cj-small">
                  {ngettext("%{count} entity", "%{count} entities", total_entities(a))}
                </span>
              </span>
            </:summary>
            <div class="cj-ent-types">
              <Cajetin.list_row
                :for={t <- a.types}
                id={"type:#{a.area}/#{t.name}"}
                dom_id={"type-#{a.area}-#{t.name}"}
                open={MapSet.member?(@open, "type:#{a.area}/#{t.name}")}
                data-type={t.name}
              >
                <:summary>
                  <span class="cj-ent-head">
                    <strong>{t.name}</strong>
                    <span class="cj-mark cj-expired">{kind_label(t.kind)}</span>
                    <span class="cj-small">
                      {ngettext("%{count} entity", "%{count} entities", t.entities)}
                    </span>
                  </span>
                </:summary>
                <.type_entities
                  page={@pages["#{a.area}/#{t.name}"]}
                  type={t}
                  area={a.area}
                  network={@network}
                  can_write={@can_write}
                />
              </Cajetin.list_row>
            </div>
          </Cajetin.list_row>
        </div>
      </section>

      <section
        :if={@me.decides != [] and @can_write}
        id="entity-types"
        aria-labelledby="entity-types-title"
      >
        <div class="cj-section-head mt-8 mb-3">
          <h2 id="entity-types-title">{gettext("Types of your areas")}</h2>
        </div>
        <p class="cj-small">
          {gettext("You own these areas, so you decide which kinds of entity exist in them.")}
        </p>
        <div class="cj-table-wrap">
          <table class="cj-table" id="entity-types-table">
            <thead>
              <tr>
                <th>{gettext("Area")}</th>
                <th>{gettext("Type")}</th>
                <th>{gettext("Kind")}</th>
                <th>{gettext("Entities")}</th>
                <th><span class="cj-sr-only">{gettext("Actions")}</span></th>
              </tr>
            </thead>
            <tbody>
              <%= for a <- @catalog, a.area in @me.decides, t <- a.types do %>
                <tr data-area={a.area} data-type={t.name}>
                  <td>{a.area}</td>
                  <td><strong>{t.name}</strong></td>
                  <td>{kind_label(t.kind)}</td>
                  <td>{t.entities}</td>
                  <td>
                    <Cajetin.button
                      :if={t.entities == 0}
                      quiet
                      type="button"
                      phx-click="retire_type"
                      phx-value-area={a.area}
                      phx-value-name={t.name}
                      aria-label={
                        gettext("Retire the type %{name} of %{area}", name: t.name, area: a.area)
                      }
                    >
                      {gettext("Retire")}
                    </Cajetin.button>
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>
        </div>
        <form id="type-form" class="cj-w-form" phx-change="type_change" phx-submit="declare_type">
          <h3>{gettext("Declare a type")}</h3>
          <div class="cj-field">
            <label for="t-area">{gettext("Area")}</label>
            <select id="t-area" name="t[area]">
              <option :for={area <- @me.decides} value={area} selected={@type_form["area"] == area}>
                {area}
              </option>
            </select>
          </div>
          <Cajetin.field
            id="t-name"
            name="t[name]"
            label={gettext("Name of the type")}
            value={@type_form["name"]}
            required
            maxlength="100"
          />
          <div class="cj-field">
            <label for="t-kind">{gettext("Kind")}</label>
            <select id="t-kind" name="t[kind]">
              <option
                :for={k <- ~w(generic system person document)a}
                value={k}
                selected={@type_form["kind"] == to_string(k)}
              >
                {kind_label(k)}
              </option>
            </select>
          </div>
          <Cajetin.field
            id="t-description"
            name="t[description]"
            label={gettext("Description (optional)")}
            value={@type_form["description"]}
            maxlength="500"
          />
          <div class="cj-row">
            <Cajetin.button type="submit" disabled={@read_only}>{gettext("Declare")}</Cajetin.button>
          </div>
        </form>
      </section>
    </Layouts.net>
    """
  end

  def render(%{live_action: :show, tombstone: tombstone} = assigns) when not is_nil(tombstone) do
    ~H"""
    <Layouts.net flash={@flash} active={:entities} {net_assigns(assigns)}>
      <div class="cj-row">
        <.link navigate={~p"/n/#{@network}/entities"}>← {gettext("Entities")}</.link>
      </div>
      <Cajetin.page_header title={gettext("Deleted entity")} />
      <section id="entity-tombstone" class="cj-card cj-ent-pad" aria-labelledby="tombstone-title">
        <h2 id="tombstone-title">{gettext("This entity was deleted")}</h2>
        <p>
          {gettext(
            "Nothing of it is kept but this record: not its name, nor its aliases, nor the text of its claims."
          )}
        </p>
        <dl class="cj-ent-facts">
          <dt>{gettext("Identifier")}</dt>
          <dd><code class="cj-key-prefix">{@tombstone.id}</code></dd>
          <dt>{gettext("Type")}</dt>
          <dd>{@tombstone.type}</dd>
          <dt>{gettext("Area")}</dt>
          <dd>{@tombstone.area}</dd>
          <dt>{gettext("Deleted by")}</dt>
          <dd>{who(@names, @tombstone.by)}</dd>
          <dt>{gettext("On")}</dt>
          <dd>{datetime(@tombstone.at)}</dd>
          <dt>{gettext("Reason")}</dt>
          <dd>{@tombstone.reason}</dd>
          <dt>{gettext("Deleted")}</dt>
          <dd>
            {ngettext("%{count} claim", "%{count} claims", @tombstone.deleted[:claims] || 0)}
          </dd>
          <dt>{gettext("Unlinked and kept")}</dt>
          <dd>
            {ngettext("%{count} claim", "%{count} claims", @tombstone.unlinked[:claims] || 0)} · {ngettext(
              "%{count} work",
              "%{count} works",
              @tombstone.unlinked[:works] || 0
            )} · {ngettext("%{count} gap", "%{count} gaps", @tombstone.unlinked[:gaps] || 0)}
          </dd>
        </dl>
      </section>
    </Layouts.net>
    """
  end

  def render(%{live_action: :show} = assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:entities} {net_assigns(assigns)}>
      <div class="cj-row">
        <.link navigate={~p"/n/#{@network}/entities"}>← {gettext("Entities")}</.link>
      </div>
      <%= if @entity do %>
        <Cajetin.page_header title={@entity.name} intro={"#{@entity.area} · #{@entity.type}"}>
          <:actions>
            <Cajetin.button
              :if={@can_write}
              id="entity-edit"
              navigate={~p"/n/#{@network}/entities/#{@entity.id}/edit"}
            >
              {gettext("Edit")}
            </Cajetin.button>
            <Cajetin.button
              :if={can_delete?(assigns, @entity.area) and not @deleting}
              id="entity-delete"
              type="button"
              danger
              phx-click="start_delete"
            >
              {gettext("Delete")}
            </Cajetin.button>
          </:actions>
        </Cajetin.page_header>

        <Cajetin.notice :if={@error} kind={:warn}>! {@error}</Cajetin.notice>
        <Cajetin.notice :if={@read_only} kind={:warn}>
          {gettext("The network is suspended: it can only be read.")}
        </Cajetin.notice>

        <section
          :if={@deleting}
          id="entity-delete-panel"
          class="cj-card cj-ent-pad"
          aria-labelledby="delete-title"
        >
          <h2 id="delete-title">{gettext("Delete this entity")}</h2>
          <p>
            {gettext(
              "Its card goes, and so do the claims that hang only on it and everything derived from their text: the history, the indexes and the caches. What hangs on other entities, and every work and gap, is unlinked and kept. Only a record with no data stays. This cannot be undone."
            )}
          </p>
          <form id="delete-form" class="cj-w-form" phx-submit="delete">
            <Cajetin.field
              id="d-reason"
              name="reason"
              type="textarea"
              label={gettext("Why it is deleted")}
              value=""
              required
              maxlength="1000"
              error={@errors["reason"]}
            />
            <div class="cj-field">
              <label for="d-confirm">
                <input type="checkbox" id="d-confirm" name="confirm" value="true" />
                {gettext("I understand that it cannot be undone")}
              </label>
              <div :if={@errors["confirm"]} class="cj-notice cj-error" role="alert">
                ! {@errors["confirm"]}
              </div>
            </div>
            <div class="cj-row">
              <Cajetin.button type="submit" danger disabled={@read_only}>
                {gettext("Delete for good")}
              </Cajetin.button>
              <Cajetin.button quiet type="button" phx-click="cancel_delete">
                {gettext("Cancel")}
              </Cajetin.button>
            </div>
          </form>
        </section>

        <section id="entity-card" class="cj-card cj-ent-pad" aria-labelledby="entity-card-title">
          <h2 id="entity-card-title">{gettext("The card")}</h2>
          <dl class="cj-ent-facts">
            <dt>{gettext("Identifier")}</dt>
            <dd><code class="cj-key-prefix">{@entity.id}</code></dd>
            <dt>{gettext("Kind")}</dt>
            <dd>{kind_label(@entity.kind)}</dd>
            <dt :if={@entity.external_id}>{gettext("External identifier")}</dt>
            <dd :if={@entity.external_id}>{@entity.external_id}</dd>
            <dt :if={@entity.aliases != []}>{gettext("Also called")}</dt>
            <dd :if={@entity.aliases != []}>{Enum.join(@entity.aliases, ", ")}</dd>
            <dt :if={@entity.responsible}>{gettext("Responsible")}</dt>
            <dd :if={@entity.responsible}>{who(@names, @entity.responsible)}</dd>
            <dt :if={@entity.kind == :system}>{gettext("Trusted system")}</dt>
            <dd :if={@entity.kind == :system} id="entity-trusted">
              <%= if @entity.trusted do %>
                <span class="cj-mark cj-active">✓ {gettext("trusted")}</span>
              <% else %>
                <span class="cj-mark cj-expired">– {gettext("not trusted")}</span>
              <% end %>
            </dd>
            <dt :if={@entity.kind == :system and @entity.webhook_url}>{gettext("Address")}</dt>
            <dd :if={@entity.kind == :system and @entity.webhook_url}>{@entity.webhook_url}</dd>
            <dt :if={@entity.kind == :person}>{gettext("Person")}</dt>
            <dd :if={@entity.kind == :person}>
              {if @entity.person_kind == :member,
                do: who(@names, @entity.member_id),
                else: gettext("external to the network")}
            </dd>
            <dt :if={@entity.kind == :document}>{gettext("Document")}</dt>
            <dd :if={@entity.kind == :document}>
              {if @entity.document_kind == :custody,
                do: @entity.document_id,
                else: gettext("external to the network")}
            </dd>
            <dt>{gettext("Created by")}</dt>
            <dd>{who(@names, @entity.author)} · {datetime(@entity.created_at)}</dd>
          </dl>
        </section>

        <.hanging_section
          id="entity-claims"
          title={gettext("Claims")}
          empty={gettext("No claim hangs on this entity.")}
          section={@entity.hanging.claims}
        >
          <li :for={c <- @entity.hanging.claims.items} data-claim={c.id}>
            <.link navigate={~p"/n/#{@network}/claims/#{c.id}"}>{excerpt(c.text)}</.link>
            <span class="cj-small">{c.area}</span>
          </li>
        </.hanging_section>

        <.hanging_section
          id="entity-works"
          title={gettext("Work")}
          empty={gettext("No work hangs on this entity.")}
          section={@entity.hanging.works}
        >
          <li :for={w <- @entity.hanging.works.items} data-work={w.id}>
            <.link navigate={~p"/n/#{@network}/work/#{w.id}"}>{w.title}</.link>
            <span class="cj-small">{w.area}</span>
          </li>
        </.hanging_section>

        <.hanging_section
          id="entity-gaps"
          title={gettext("Gaps")}
          empty={gettext("No gap hangs on this entity.")}
          section={@entity.hanging.gaps}
        >
          <li :for={g <- @entity.hanging.gaps.items} data-gap={g.id}>
            {excerpt(g.question)} <span class="cj-small">{g.area}</span>
          </li>
        </.hanging_section>

        <section id="entity-history" aria-labelledby="entity-history-title">
          <div class="cj-section-head mt-8 mb-3">
            <h2 id="entity-history-title">{gettext("History")}</h2>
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
                <tr :for={h <- Enum.reverse(@entity.history)} data-kind={h.kind}>
                  <td>{datetime(h.at)}</td>
                  <td>{who(@names, h.by)}</td>
                  <td>{history_label(h.kind)}</td>
                  <td>{h.reason || "—"}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      <% else %>
        <Cajetin.page_header title={gettext("Entity")} />
      <% end %>
    </Layouts.net>
    """
  end

  def render(%{live_action: action} = assigns) when action in [:new, :edit] do
    assigns =
      assign(assigns,
        kind: kind_of(assigns.catalog, assigns.form),
        types: types_of(assigns.catalog, assigns.form["area"]),
        back:
          if(action == :edit and assigns.entity,
            do: ~p"/n/#{assigns.network}/entities/#{assigns.entity.id}",
            else: ~p"/n/#{assigns.network}/entities"
          )
      )

    ~H"""
    <Layouts.net flash={@flash} active={:entities} {net_assigns(assigns)}>
      <div class="cj-row">
        <.link navigate={@back}>← {gettext("Back")}</.link>
      </div>
      <Cajetin.page_header title={
        if @live_action == :new, do: gettext("New entity"), else: gettext("Edit entity")
      } />
      <Cajetin.notice :if={@read_only} kind={:warn}>
        {gettext("The network is suspended: it cannot be saved.")}
      </Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>{@error}</Cajetin.notice>
      <Cajetin.notice :if={not @can_write} kind={:warn}>
        {gettext("You can read entities but not write them.")}
      </Cajetin.notice>

      <form
        :if={@can_write and (@live_action == :new or @entity)}
        id="entity-form"
        class="cj-w-form"
        phx-change="change"
        phx-submit={if @live_action == :new, do: "create", else: "save"}
      >
        <div :if={@live_action == :new} class="cj-w-formrow">
          <div class="cj-field">
            <label for="e-area">{gettext("Area")}</label>
            <select id="e-area" name="e[area]">
              <option :for={a <- @catalog} value={a.area} selected={@form["area"] == a.area}>
                {a.area}
              </option>
            </select>
          </div>
          <div class="cj-field">
            <label for="e-type">{gettext("Type")}</label>
            <select id="e-type" name="e[type]">
              <option :for={t <- @types} value={t.name} selected={@form["type"] == t.name}>
                {t.name}
              </option>
            </select>
          </div>
        </div>
        <Cajetin.field
          id="e-name"
          name="e[name]"
          label={gettext("Name")}
          value={@form["name"]}
          required
          maxlength="200"
          error={@errors["name"]}
        />
        <Cajetin.field
          id="e-aliases"
          name="e[aliases]"
          label={gettext("Other names (separated by commas)")}
          value={@form["aliases"]}
        />
        <Cajetin.field
          id="e-external-id"
          name="e[external_id]"
          label={gettext("Identifier in its own system (optional)")}
          value={@form["external_id"]}
          maxlength="200"
          error={@errors["external_id"]}
        />

        <div :if={@kind == :system} id="kind-system" class="cj-w-form">
          <%= if @trust? do %>
            <Cajetin.field
              id="e-webhook"
              name="e[webhook_url]"
              label={gettext("Address of the system")}
              value={@form["webhook_url"]}
              maxlength="2000"
            />
            <div class="cj-field">
              <label for="e-trusted">
                <input type="hidden" name="e[trusted]" value="false" />
                <input
                  type="checkbox"
                  id="e-trusted"
                  name="e[trusted]"
                  value="true"
                  checked={@form["trusted"] == "true"}
                />
                {gettext("Trusted system")}
              </label>
              <span class="cj-small">
                {gettext("Changing the type or the address turns it off until you declare it again.")}
              </span>
            </div>
          <% else %>
            <p id="trust-admin-only" class="cj-small">
              {gettext("Only the administrator of the network declares a system trusted.")}
            </p>
          <% end %>
        </div>

        <div :if={@kind == :person} id="kind-person" class="cj-w-form">
          <div class="cj-field">
            <label for="e-person-kind">{gettext("Person")}</label>
            <select id="e-person-kind" name="e[person_kind]">
              <option value="external" selected={@form["person_kind"] == "external"}>
                {gettext("external to the network")}
              </option>
              <option value="member" selected={@form["person_kind"] == "member"}>
                {gettext("member of the network")}
              </option>
            </select>
          </div>
          <Cajetin.field
            :if={@form["person_kind"] == "member"}
            id="e-member"
            name="e[member_id]"
            label={gettext("Member")}
            value={@form["member_id"]}
          />
        </div>

        <div :if={@kind == :document} id="kind-document" class="cj-w-form">
          <div class="cj-field">
            <label for="e-document-kind">{gettext("Document")}</label>
            <select id="e-document-kind" name="e[document_kind]">
              <option value="external" selected={@form["document_kind"] == "external"}>
                {gettext("external to the network")}
              </option>
              <option value="custody" selected={@form["document_kind"] == "custody"}>
                {gettext("in custody of the network")}
              </option>
            </select>
          </div>
          <Cajetin.field
            :if={@form["document_kind"] == "custody"}
            id="e-document"
            name="e[document_id]"
            label={gettext("Document identifier")}
            value={@form["document_id"]}
          />
        </div>

        <Cajetin.field
          :if={@live_action == :edit}
          id="e-reason"
          name="e[reason]"
          label={gettext("Why (optional)")}
          value={@form["reason"]}
          maxlength="1000"
        />

        <p class="cj-small">
          {gettext("Never write personal or changing data here: it lives in its own system.")}
        </p>
        <div class="cj-row">
          <Cajetin.button type="submit" disabled={@read_only}>{gettext("Save")}</Cajetin.button>
          <Cajetin.button quiet navigate={@back}>{gettext("Cancel")}</Cajetin.button>
        </div>
      </form>
    </Layouts.net>
    """
  end

  attr :entity, :map, required: true
  attr :network, :string, required: true

  defp entity_link(assigns) do
    ~H"""
    <.link navigate={~p"/n/#{@network}/entities/#{@entity.id}"} class="cj-ent-link">
      <strong>{@entity.name}</strong>
      <span class="cj-small">{@entity.area} · {@entity.type}</span>
      <span :if={@entity.external_id} class="cj-small">{@entity.external_id}</span>
    </.link>
    """
  end

  attr :page, :any, default: nil
  attr :type, :map, required: true
  attr :area, :string, required: true
  attr :network, :string, required: true
  attr :can_write, :boolean, required: true

  defp type_entities(assigns) do
    ~H"""
    <div class="cj-ent-entities">
      <p :if={@type.description} class="cj-small">{@type.description}</p>
      <p :if={@page == nil} class="cj-small">{gettext("Loading…")}</p>
      <Cajetin.empty :if={@page && @page.entities == []}>
        <span>{gettext("There are no entities of this type yet.")}</span>
      </Cajetin.empty>
      <ul :if={@page && @page.entities != []} class="cj-ent-list">
        <li :for={e <- @page.entities} data-entity={e.id}>
          <.entity_link entity={e} network={@network} />
        </li>
      </ul>
      <p :if={@page && @page.entities != []} class="cj-small">
        {gettext("Showing %{shown} of %{total}",
          shown: Format.number(length(@page.entities)),
          total: Format.number(@page.total)
        )}
      </p>
      <button
        :if={@page && @page.next_cursor}
        type="button"
        class="cj-btn cj-btn-ghost"
        phx-click="more"
        phx-value-id={"#{@area}/#{@type.name}"}
      >
        {gettext("Show 20 more")}
      </button>
      <Cajetin.button
        :if={@can_write}
        quiet
        navigate={~p"/n/#{@network}/entities/new?#{[area: @area, type: @type.name]}"}
      >
        {gettext("New %{type}", type: @type.name)}
      </Cajetin.button>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :empty, :string, required: true
  attr :section, :map, required: true
  slot :inner_block, required: true

  defp hanging_section(assigns) do
    ~H"""
    <section id={@id} aria-labelledby={@id <> "-title"}>
      <div class="cj-section-head mt-8 mb-3">
        <h2 id={@id <> "-title"}>{@title} ({@section.total})</h2>
      </div>
      <Cajetin.empty :if={@section.items == []}>
        <span>{@empty}</span>
      </Cajetin.empty>
      <ul :if={@section.items != []} class="cj-ent-list">{render_slot(@inner_block)}</ul>
    </section>
    """
  end
end
