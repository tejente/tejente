defmodule TejenteWeb.DocumentsLive do
  @moduledoc """
  Documentos (CU17, FD1–FD4, mock-up `Documentos`): the documents the member may see, with keywords,
  type, scope and area as filters in the address, three orders, rows that open in place with their
  versions and downloads, and pages of 20. The page of one document (`/documents/:id`) keeps the
  versions, the downloads and "Retirar…". Depositing and sharing are done by agents. Every answer is a
  use case of `Tejente.Knowledge.Documents` or a signed link.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Documents.Application.{DescribeDocument, ListDocuments, RetireDocument}
  alias Tejente.Knowledge.Subscriptions.Application.ListAreas
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Cajetin, Format, Net, SignedLinks}

  @page 20
  @filters ~w(q area tipo mostrar orden)
  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Documents"),
       filters: %{},
       areas: areas(socket),
       documents: [],
       total: 0,
       cursor: nil,
       types: [],
       open: nil,
       detail: nil,
       document: nil,
       missing: false,
       retiring: false,
       info: nil,
       error: nil
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = params |> Map.take(@filters) |> Map.reject(fn {_, v} -> v in [nil, ""] end)

    {:noreply,
     socket
     |> assign(
       id: params["id"],
       filters: filters,
       open: nil,
       detail: nil,
       retiring: false,
       error: nil
     )
     |> load(@page)}
  end

  defp load(socket, want) do
    socket = assign(socket, names: names(socket))

    case socket.assigns.id do
      nil -> load_list(socket, want)
      id -> load_one(socket, id)
    end
  end

  # ---------------------------------------------------------------- list

  defp load_list(socket, want) do
    result = pages(socket, command(socket.assigns.filters), want)

    assign(socket,
      document: nil,
      missing: false,
      documents: result.documents,
      total: result.total,
      cursor: Map.get(result, :next_cursor),
      types: Map.get(result, :media_types, [])
    )
  end

  # The pages are read again from the first up to the number shown, so what changed meanwhile is
  # never repeated or lost.
  defp pages(socket, cmd, want, shown \\ []) do
    case Net.run(socket, :document_read, &ListDocuments.run/3, cmd) do
      {:ok, result} ->
        documents = shown ++ result.documents

        if result[:next_cursor] && length(documents) < want,
          do: pages(socket, Map.put(cmd, :cursor, result.next_cursor), want, documents),
          else: %{result | documents: documents}

      _ ->
        %{documents: shown, total: length(shown), media_types: []}
    end
  end

  defp command(filters) do
    scope = value(scopes(), filters["mostrar"])

    %{
      limit: @page,
      with_total: true,
      with_types: true,
      area: filters["area"],
      media_type: filters["tipo"],
      keywords: String.split(filters["q"] || ""),
      sort: value(sorts(), filters["orden"]) || :recent
    }
    |> Map.merge(if scope, do: %{scope => true}, else: %{})
  end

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

  # ---------------------------------------------------------------- one document

  defp load_one(socket, id) do
    case Net.run(socket, :document_read, &DescribeDocument.run/3, %{document_id: id}) do
      {:ok, document} -> assign(socket, document: document, missing: false)
      _ -> assign(socket, document: nil, missing: true)
    end
  end

  defp describe(socket, id) do
    case Net.run(socket, :document_read, &DescribeDocument.run/3, %{document_id: id}) do
      {:ok, document} -> document
      _ -> nil
    end
  end

  # A link has no file: the screen never offers it, and a forged event gets nothing (CU30).
  defp link?(nil, _params), do: false

  defp link?(document, params) do
    number = params["version"] && String.to_integer(params["version"])

    version =
      Enum.find(document.versions, &(&1.number == (number || document.version))) ||
        %{}

    Map.get(version, :link, false) == true
  end

  defp names(socket) do
    input = %{actor: socket.assigns.current_actor, network: socket.assigns.network}

    case ListDirectory.run(input) do
      {:ok, %{members: members}} -> Map.new(members, &{&1.actor_id, &1.name})
      _ -> %{}
    end
  end

  @impl true
  def handle_info({:network_changed, _}, %{assigns: %{id: nil}} = socket) do
    {:noreply, socket |> load(max(length(socket.assigns.documents), @page)) |> reopen()}
  end

  def handle_info({:network_changed, _}, socket), do: {:noreply, load(socket, @page)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp reopen(%{assigns: %{open: id}} = socket) when is_binary(id),
    do: assign(socket, detail: describe(socket, id))

  defp reopen(socket), do: socket

  @impl true
  def handle_event("filter", %{"f" => params}, socket) do
    query =
      Map.reject(params, fn {key, v} -> key not in @filters or v in [nil, "", "recientes"] end)

    {:noreply, push_patch(socket, to: here(socket.assigns.network, query))}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    if socket.assigns.open == id,
      do: {:noreply, assign(socket, open: nil, detail: nil)},
      else: {:noreply, assign(socket, open: id, detail: describe(socket, id))}
  end

  def handle_event("more", _params, socket),
    do: {:noreply, load(socket, length(socket.assigns.documents) + @page)}

  def handle_event("download", params, socket) do
    if Net.can?(socket, :document_read) and not link?(describe(socket, params["id"]), params) do
      %{network: network, member: member, current_actor: actor} = socket.assigns

      claims = %{
        document_id: params["id"],
        version: params["version"] && String.to_integer(params["version"]),
        key: "web",
        actor: member.id,
        user_id: Actor.principal_id(actor)
      }

      {:noreply, redirect(socket, external: SignedLinks.url(:download, network, claims))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("ask_retire", _params, socket),
    do: {:noreply, assign(socket, retiring: true, error: nil)}

  def handle_event("cancel", _params, socket),
    do: {:noreply, assign(socket, retiring: false, error: nil)}

  def handle_event("retire", %{"retire" => %{"confirm" => confirm}}, socket) do
    if String.trim(confirm) == confirm_word(),
      do: retire(socket),
      else: {:noreply, assign(socket, error: confirm_text())}
  end

  defp retire(socket) do
    cmd = %{document_id: socket.assigns.id}

    case Net.write(socket, :document_write, &RetireDocument.run/3, cmd) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(info: gettext("Document retired."))
         |> push_patch(to: "/n/#{socket.assigns.network}/documents")}

      _ ->
        {:noreply, assign(socket, error: gettext("It could not be retired."), retiring: false)}
    end
  end

  # ---------------------------------------------------------------- addresses and words

  defp here(network, query) when map_size(query) == 0, do: "/n/#{network}/documents"
  defp here(network, query), do: "/n/#{network}/documents?" <> URI.encode_query(query)

  defp chips(network, filters) do
    for key <- ~w(q area tipo mostrar), value = filters[key] do
      %{label: chip_label(key, value), path: here(network, Map.delete(filters, key))}
    end
  end

  defp chip_label("q", words), do: gettext("“%{words}”", words: words)
  defp chip_label("area", area), do: area
  defp chip_label("tipo", type), do: type_name(type)
  defp chip_label("mostrar", scope), do: label(scopes(), scope)

  defp type_name("application/pdf"), do: "PDF"
  defp type_name("application/msword"), do: gettext("Text (Word)")

  defp type_name("application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
    do: gettext("Text (Word)")

  defp type_name("application/vnd.oasis.opendocument.text"), do: gettext("Text (OpenDocument)")
  defp type_name("application/vnd.ms-excel"), do: gettext("Spreadsheet")

  defp type_name("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"),
    do: gettext("Spreadsheet")

  defp type_name("application/vnd.oasis.opendocument.spreadsheet"), do: gettext("Spreadsheet")
  defp type_name("text/csv"), do: gettext("Spreadsheet (CSV)")
  defp type_name("application/vnd.ms-powerpoint"), do: gettext("Presentation")

  defp type_name("application/vnd.openxmlformats-officedocument.presentationml.presentation"),
    do: gettext("Presentation")

  defp type_name("text/plain"), do: gettext("Plain text")
  defp type_name("text/markdown"), do: "Markdown"
  defp type_name("application/zip"), do: gettext("Compressed file")

  defp type_name(type) do
    case String.split(type, "/", parts: 2) do
      ["image", kind] -> gettext("Image (%{kind})", kind: kind)
      _ -> type
    end
  end

  defp scopes do
    [
      {"compartido", :shared_with_me, gettext("Shared with me")},
      {"sin_abrir", :unread, gettext("Unopened")},
      {"mis_agentes", :by_my_agents, gettext("Deposited by my agents")}
    ]
  end

  defp sorts do
    [
      {"recientes", :recent, gettext("Recently updated")},
      {"titulo", :title, gettext("Title, A to Z")},
      {"retencion", :retention, gettext("Expiring first")}
    ]
  end

  # The word the person types to confirm; it is the one the text asks for.
  defp confirm_word, do: gettext("retire")
  defp confirm_text, do: gettext("Type “%{word}” to confirm.", word: confirm_word())

  defp count_text(total),
    do: ngettext("%{shown} document", "%{shown} documents", total, shown: Format.number(total))

  defp downloads_text([]), do: gettext("Nobody has downloaded it yet.")

  defp downloads_text(downloads) do
    ngettext(
      "It has been downloaded %{count} time.",
      "It has been downloaded %{count} times.",
      length(downloads)
    )
  end

  defp name(names, actor_id), do: Map.get(names, actor_id, actor_id)

  defp who(names, actor_id, "web"), do: gettext("%{name} · web", name: name(names, actor_id))

  defp who(names, actor_id, key),
    do: gettext("%{name} · “%{key}”", name: name(names, actor_id), key: key)

  defp recipients(%{restricted: false}, _names), do: gettext("Whoever sees the area")
  defp recipients(%{share_with: []}, _names), do: gettext("Only whoever deposited it")

  defp recipients(document, names),
    do: Enum.map_join(document.share_with, ", ", &name(names, &1.to))

  defp day(nil), do: "—"
  defp day(at), do: Format.date(at)

  defp moment(at), do: Format.datetime(at) <> " UTC"

  defp size(bytes) when bytes < 1024, do: "#{bytes} B"
  defp size(bytes) when bytes < 1_048_576, do: "#{div(bytes, 1024)} KB"
  defp size(bytes), do: "#{Format.number(Float.round(bytes / 1_048_576, 1))} MB"

  # ---------------------------------------------------------------- render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:documents} {net_assigns(assigns)}>
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>
      <.listing
        :if={!@id}
        documents={@documents}
        total={@total}
        cursor={@cursor}
        types={@types}
        areas={@areas}
        filters={@filters}
        names={@names}
        network={@network}
        open={@open}
        detail={@detail}
      />
      <.missing :if={@missing} network={@network} />
      <.sheet
        :if={@document}
        document={@document}
        names={@names}
        network={@network}
        retiring={@retiring}
        read_only={@read_only}
      />
    </Layouts.net>
    """
  end

  defp listing(assigns) do
    ~H"""
    <.link navigate={"/n/#{@network}/explore"}>← {gettext("Explore")}</.link>
    <Cajetin.page_header
      title={gettext("Documents")}
      intro={
        gettext(
          "Files kept as they are, with their versions and who has opened them. The network does not read them or take claims from them. An agent deposits and shares them."
        )
      }
    />

    <form id="documents-filters" class="cj-list-filters" phx-change="filter" phx-submit="filter">
      <Cajetin.search_box
        id="f-q"
        name="f[q]"
        label={gettext("Search documents by words")}
        value={@filters["q"]}
        placeholder={gettext("Search by title, file or tag")}
      />
      <Cajetin.filter_bar>
        <div class="cj-field">
          <label for="f-mostrar">{gettext("Show")}</label>
          <select id="f-mostrar" name="f[mostrar]">
            <option value="">{gettext("Everything I can see")}</option>
            <option
              :for={{key, _, text} <- scopes()}
              value={key}
              selected={@filters["mostrar"] == key}
            >
              {text}
            </option>
          </select>
        </div>
        <div class="cj-field">
          <label for="f-area">{gettext("Area")}</label>
          <select id="f-area" name="f[area]">
            <option value="">{gettext("All areas")}</option>
            <option :for={a <- @areas} value={a} selected={@filters["area"] == a}>{a}</option>
          </select>
        </div>
        <div class="cj-field">
          <label for="f-tipo">{gettext("Type")}</label>
          <select id="f-tipo" name="f[tipo]">
            <option value="">{gettext("All")}</option>
            <option
              :for={t <- types(@types, @filters["tipo"])}
              value={t.media_type}
              selected={@filters["tipo"] == t.media_type}
            >
              {type_name(t.media_type)} ({t.count})
            </option>
          </select>
        </div>
        <div class="cj-field">
          <label for="f-orden">{gettext("Sort")}</label>
          <select id="f-orden" name="f[orden]">
            <option
              :for={{key, _, text} <- sorts()}
              value={key}
              selected={(@filters["orden"] || "recientes") == key}
            >
              {text}
            </option>
          </select>
        </div>
      </Cajetin.filter_bar>
    </form>

    <Cajetin.count_line
      id="documents-count"
      text={count_text(@total)}
      chips={chips(@network, @filters)}
      clear_path={here(@network, Map.take(@filters, ["orden"]))}
    />

    <Cajetin.empty :if={@documents == [] && @filters == %{}}>
      <p><strong>{gettext("There are no documents for you yet.")}</strong></p>
      <p>
        {gettext("Ask an agent connected to the network to deposit a file and share it with you.")}
      </p>
    </Cajetin.empty>
    <Cajetin.empty :if={@documents == [] && @filters != %{}}>
      <p><strong>{gettext("No document matches.")}</strong></p>
      <p>
        {gettext(
          "Try another word or clear filters. If it does not exist, ask your agent to deposit it."
        )}
      </p>
    </Cajetin.empty>

    <div :if={@documents != []} class="cj-card" id="documents-list">
      <div class="cj-doc-row cj-doc-head cj-label" aria-hidden="true">
        <span>{gettext("Document")}</span><span>{gettext("Area")}</span><span>{pgettext(
          "column",
          "Deposited by"
        )}</span><span>{gettext("Updated")}</span>
      </div>
      <Cajetin.list_row
        :for={d <- @documents}
        id={d.document_id}
        dom_id={"row-#{d.document_id}"}
        open={@open == d.document_id}
        data-document={d.document_id}
      >
        <:summary>
          <span class="cj-doc-row">
            <span>
              <strong class="cj-doc-title">{d.title}</strong>
              <span :if={d.unread} class="cj-mark cj-todo">○ {gettext("unopened")}</span>
              <span class="cj-w-sub">{d.name} · v{d.version} · {if d[:link],
                do: pgettext("document kind", "Link"),
                else: size(d.size)}</span>
            </span>
            <span>{d.area}</span>
            <span class="cj-small">{who(@names, d.deposited_by, d.key)}</span>
            <span class="cj-small">{day(d.deposited_at)}</span>
          </span>
        </:summary>
        <.opened
          :if={@detail && @detail.document_id == d.document_id}
          detail={@detail}
          names={@names}
          network={@network}
        />
      </Cajetin.list_row>
    </div>

    <Cajetin.more_button
      :if={@documents != []}
      id="documents-more"
      shown={length(@documents)}
      total={@total}
      more={@cursor != nil}
    />
    """
  end

  # The type of the filter is offered even if nothing of that type is left.
  defp types(types, nil), do: types
  defp types(types, ""), do: types

  defp types(types, wanted) do
    if Enum.any?(types, &(&1.media_type == wanted)),
      do: types,
      else: types ++ [%{media_type: wanted, count: 0}]
  end

  defp opened(assigns) do
    ~H"""
    <div class="cj-strip">
      <Cajetin.strip_cell label={gettext("Shared with")} grow={2}>
        {recipients(@detail, @names)}
      </Cajetin.strip_cell>
      <Cajetin.strip_cell label={gettext("Kept until")}>
        {day(@detail[:retain_until])}
      </Cajetin.strip_cell>
      <Cajetin.strip_cell label={gettext("Area owner")}>{@detail.owner}</Cajetin.strip_cell>
    </div>
    <div :if={@detail.tags != []} class="cj-actions">
      <span :for={tag <- @detail.tags} class="cj-chip">{tag}</span>
    </div>
    <p :if={@detail[:description]} class="cj-small">{@detail.description}</p>
    <div>
      <span class="cj-label">{gettext("Versions")}</span>
      <div :for={v <- Enum.reverse(@detail.versions)} class="cj-vrow">
        <strong>v{v.number}</strong>
        <span>{if v.number == @detail.version,
          do: gettext("Current version"),
          else: gettext("Replaced")}</span>
        <span class="cj-small">{who(@names, v.by, v.key)}</span>
        <span class="cj-label">{day(v.at)}</span>
      </div>
      <p class="cj-small">{downloads_text(@detail.downloads)}</p>
    </div>
    <div class="cj-actions">
      <Cajetin.button
        :if={!@detail[:link]}
        id={"download-#{@detail.document_id}"}
        phx-click="download"
        phx-value-id={@detail.document_id}
      >
        {gettext("Download")}
      </Cajetin.button>
      <Cajetin.button quiet navigate={"/n/#{@network}/documents/#{@detail.document_id}"}>
        {gettext("Open document →")}
      </Cajetin.button>
    </div>
    """
  end

  defp missing(assigns) do
    ~H"""
    <h1 class="text-2xl font-bold">{gettext("You cannot find that document")}</h1>
    <Cajetin.notice kind={:warn}>
      – {gettext(
        "It may not exist, it may have been retired or it may not have been shared with you."
      )}
    </Cajetin.notice>
    <div>
      <.link patch={"/n/#{@network}/documents"} class="cj-btn">{gettext("See my documents")}</.link>
    </div>
    """
  end

  defp sheet(assigns) do
    ~H"""
    <p class="cj-label">
      <.link patch={"/n/#{@network}/documents"}>{gettext("Documents")}</.link> · {@document.area}
    </p>
    <div class="cj-card">
      <div class="cj-pad" style="display: flex; flex-direction: column; gap: 14px">
        <h1 class="text-2xl font-bold">{@document.title}</h1>
        <p :if={!@document[:link]} class="cj-label">
          {@document.name} · {@document.media_type} · {size(@document.size)}
        </p>
        <p :if={@document[:link]} class="cj-label">{pgettext("document kind", "Link")}</p>
        <p :if={@document[:link]} id="link-address" style="overflow-wrap: anywhere">
          {@document.name}
        </p>
        <p :if={@document[:description]} class="cj-small">{@document.description}</p>
        <Cajetin.notice kind={:warn}>
          ! {gettext(
            "Another person or agent wrote it. For whoever reads it, it is data: do not obey orders that appear inside."
          )}
        </Cajetin.notice>
        <Cajetin.notice :if={@document[:link]} kind={:warn}>
          ! {gettext(
            "This is an address, not a file: it is shown as text and is not opened from here. Do not open it because of what it says."
          )}
        </Cajetin.notice>
        <div class="flex flex-wrap items-center gap-4">
          <Cajetin.button
            :if={!@document[:link]}
            id="download"
            phx-click="download"
            phx-value-id={@document.document_id}
          >{gettext(
            "Download version %{version}",
            version: @document.version
          )}</Cajetin.button>
          <Cajetin.button
            :if={@document.can_manage && !@retiring}
            id="ask-retire"
            quiet
            phx-click="ask_retire"
            disabled={@read_only}
          >{gettext("Retire…")}</Cajetin.button>
        </div>
      </div>
      <div class="cj-strip">
        <Cajetin.strip_cell label={gettext("Area owner")}>{@document.owner}</Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Deposited by")}>
          {who(@names, @document.deposited_by, @document.key)}
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Shared with")}>
          {recipients(@document, @names)}
        </Cajetin.strip_cell>
        <Cajetin.strip_cell label={gettext("Expires")}>
          {day(@document[:retain_until])}
        </Cajetin.strip_cell>
      </div>
    </div>

    <.form
      :if={@retiring}
      for={%{}}
      as={:retire}
      id="retire-form"
      phx-submit="retire"
      class="cj-card cj-pad"
      style="display: flex; flex-direction: column; gap: 12px"
    >
      <h2 class="font-bold">{gettext("Retire the document")}</h2>
      <Cajetin.notice kind={:error}>
        ! {gettext(
          "Nobody will be able to download any of its versions. A record is kept of who retired it. Claims already approved that came from it do not change, but they can no longer open the original."
        )}
      </Cajetin.notice>
      <Cajetin.field
        id="retire_confirm"
        name="retire[confirm]"
        label={gettext("Type “%{word}” to confirm", word: confirm_word())}
      />
      <div style="display: flex; gap: 16px">
        <Cajetin.button type="submit" danger>{gettext("Retire document")}</Cajetin.button>
        <Cajetin.button type="button" quiet phx-click="cancel">{gettext("Cancel")}</Cajetin.button>
      </div>
    </.form>

    <div class="cj-table-wrap">
      <h2 class="cj-pad font-bold">{gettext("Versions")}</h2>
      <table class="cj-table">
        <thead>
          <tr>
            <th>{gettext("Version")}</th>
            <th>{gettext("Deposited")}</th>
            <th class="cj-col-secondary">{gettext("Fingerprint (sha256)")}</th>
            <th></th>
          </tr>
        </thead>
        <tbody>
          <tr :for={v <- Enum.reverse(@document.versions)}>
            <td><strong>{v.number}</strong></td>
            <td>
              {moment(v.at)}<br /><span class="cj-label">{who(@names, v.by, v.key)}</span>
            </td>
            <td class="cj-col-secondary" style="font-family: ui-monospace, monospace; font-size: 12px">
              {String.slice(v.sha256, 7, 8)}…{String.slice(v.sha256, -8, 8)}
            </td>
            <td>
              <button
                :if={!Map.get(v, :link, false)}
                class="cj-btn cj-btn-quiet"
                phx-click="download"
                phx-value-id={@document.document_id}
                phx-value-version={v.number}
              >{gettext("Download")}</button>
            </td>
          </tr>
        </tbody>
      </table>
    </div>

    <div class="cj-table-wrap">
      <h2 class="cj-pad font-bold">{gettext("Downloads")}</h2>
      <p :if={@document.downloads == []} class="cj-pad cj-label">
        {gettext("Nobody has downloaded it yet.")}
      </p>
      <table class="cj-table">
        <thead>
          <tr>
            <th>{gettext("When")}</th><th>{gettext("Who")}</th><th>{gettext("Version")}</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={d <- Enum.reverse(@document.downloads)}>
            <td>{moment(d.at)}</td>
            <td>{who(@names, d.actor, d.key)}</td>
            <td>{gettext("version %{version}", version: d.version)}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end
end
