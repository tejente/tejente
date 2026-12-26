defmodule TejenteWeb.ContributeLive do
  @moduledoc """
  Aportar (WB11, mock-up Aportar): write one claim, or send a document. The area says who reviews it or
  that it is published at once; a duplicate is warned about before sending (`propose` with `dry_run`);
  a document becomes a job whose proposals arrive in the inbox of the area's owner. `?about=<claim>`
  proposes a change of that claim; `?question=<text>` prefills the wording (a weak question from
  the inbox, ADR-036).
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Ingest.Application.{Ingest, ListImports}
  alias Tejente.Knowledge.Search.Application.GetClaim
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Subscriptions.Application.ListAreas
  alias TejenteWeb.{Cajetin, Composition, Net, Proposal}

  @max_bytes 10_000_000

  @impl true
  def mount(params, _session, socket) do
    socket =
      socket
      |> assign(
        page_title: gettext("Contribute"),
        tab: :write,
        error: nil,
        info: nil,
        violations: [],
        duplicate: nil
      )
      |> assign(
        draft: draft(params),
        request: Net.request_id(),
        about: about(socket, params["about"])
      )
      |> assign(areas: areas(socket), imports: [], extensions: extensions())

    socket =
      allow_upload(socket, :doc,
        accept: socket.assigns.extensions,
        max_entries: 1,
        max_file_size: @max_bytes
      )

    {:ok, load_imports(socket)}
  end

  # A weak question arrives already written so the owner only completes the wording.
  defp draft(params) do
    case String.trim(params["question"] || "") do
      "" -> %{}
      question -> %{"text" => question}
    end
  end

  defp about(_socket, nil), do: nil

  defp about(socket, id) do
    case Net.run(socket, :claim_read, &GetClaim.run/3, %{id: id}) do
      {:ok, claim} -> claim
      _ -> nil
    end
  end

  defp extensions, do: Enum.map(Composition.readable_types(), &elem(&1, 1))

  defp areas(socket) do
    case Net.run(socket, :area_read, &ListAreas.run/3, %{depth: 5}) do
      {:ok, areas} -> areas
      _ -> []
    end
  end

  defp load_imports(socket) do
    case Net.run(socket, :claim_ingest, &ListImports.run/3, %{limit: 5}) do
      {:ok, %{imports: imports}} -> assign(socket, :imports, imports)
      _ -> socket
    end
  end

  @impl true
  def handle_info({:network_changed, _}, socket), do: {:noreply, load_imports(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("tab", %{"tab" => tab}, socket),
    do: {:noreply, assign(socket, tab: String.to_existing_atom(tab), error: nil, info: nil)}

  def handle_event("validate", _params, socket), do: {:noreply, socket}

  # Writing: first a dry run (violations, possible duplicate), then the real proposal.
  def handle_event("write", %{"write" => draft}, socket) do
    # A rejected request is remembered under its id, so each new attempt is a new request;
    # the id then stays for "send anyway" and is renewed once it is sent.
    socket =
      assign(socket,
        draft: draft,
        request: Net.request_id(),
        info: nil,
        error: nil,
        violations: [],
        duplicate: nil
      )

    {:noreply, proposed(socket, Proposal.submit(socket, command(socket)))}
  end

  def handle_event("send_anyway", _params, socket),
    do: {:noreply, proposed(socket, Proposal.send_now(socket, command(socket)))}

  def handle_event("upload", %{"upload" => %{"area" => area}}, socket) do
    entries = socket.assigns.uploads.doc.entries

    if entries == [] do
      {:noreply, assign(socket, error: gettext("Choose a file."), info: nil)}
    else
      [file] =
        consume_uploaded_entries(socket, :doc, fn %{path: path}, entry ->
          {:ok,
           %{content: File.read!(path), name: entry.client_name, media_type: entry.client_type}}
        end)

      cmd = %{
        request_id: Net.request_id(),
        area: area,
        source: %{location: "upload://" <> file.name, file: file}
      }

      case Net.run(socket, :claim_ingest, &Ingest.run/3, cmd) do
        {:ok, %{status: :rejected, violations: v}} ->
          {:noreply, assign(socket, violations: v, info: nil, error: nil)}

        {:ok, _queued} ->
          {:noreply,
           socket
           |> assign(
             info: gettext("Document sent: it is being read."),
             error: nil,
             violations: []
           )
           |> load_imports()}

        {:error, error} ->
          {:noreply, assign(socket, error: Net.message(error))}
      end
    end
  end

  defp command(socket),
    do: Proposal.command(socket.assigns.draft, socket.assigns.request, socket.assigns.about)

  defp proposed(socket, {sent, id}) when sent in [:published, :queued],
    do:
      assign(socket,
        info: {sent, id},
        draft: %{},
        duplicate: nil,
        violations: [],
        request: Net.request_id()
      )

  defp proposed(socket, {:duplicate, claim}), do: assign(socket, duplicate: claim)

  defp proposed(socket, {:rejected, violations}),
    do: assign(socket, violations: violations, duplicate: nil)

  defp proposed(socket, {:error, message}), do: assign(socket, error: message)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:contribute} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("Contribute")}
        intro={
          gettext("Write a claim or upload a document. The network reviews it before publishing it.")
        }
      />
      <div role="tablist" class="cj-tabs">
        <button
          id="tab-write"
          role="tab"
          aria-selected={@tab == :write}
          class="cj-tab"
          phx-click="tab"
          phx-value-tab="write"
        >
          {gettext("Write")}
        </button>
        <button
          id="tab-upload"
          role="tab"
          aria-selected={@tab == :upload}
          class="cj-tab"
          phx-click="tab"
          phx-value-tab="upload"
        >
          {gettext("Upload a document")}
        </button>
      </div>

      <Cajetin.notice :if={@info} kind={:ok}>{info(@info, @network)}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>
      <Cajetin.notice :for={v <- @violations} kind={:error}>
        ! {gettext("Not sent: %{message}", message: violation(v))}
      </Cajetin.notice>

      <div :if={@about} class="cj-card cj-pad">
        <p class="cj-label">{gettext("You are proposing a change to this claim")}</p>
        <p>{@about.text}</p>
      </div>

      <Proposal.duplicate_warning :if={@duplicate} claim={@duplicate}>
        <Cajetin.button navigate={"/n/#{@network}/contribute?about=#{@duplicate.id}"}>{gettext(
          "Propose a change"
        )}</Cajetin.button>
        <Cajetin.button id="send-anyway" quiet phx-click="send_anyway">{gettext("Send anyway")}</Cajetin.button>
      </Proposal.duplicate_warning>

      <.form
        :if={@tab == :write}
        for={%{}}
        as={:write}
        id="write-form"
        phx-submit="write"
        class="cj-card"
      >
        <div class="cj-pad" style="display: flex; flex-direction: column; gap: 16px">
          <div class="cj-field">
            <label for="write_area">{gettext("Area")}</label>
            <select id="write_area" name="write[area]">
              <option
                :for={a <- @areas}
                value={a.id}
                selected={a.id == (@draft["area"] || (@about && @about.area))}
              >
                {a.id} — {who(a)}
              </option>
            </select>
          </div>
          <Cajetin.field
            id="write_text"
            name="write[text]"
            label={gettext("What you want the network to know")}
            type="textarea"
            rows="3"
            value={@draft["text"]}
          />
          <Cajetin.field
            id="write_location"
            name="write[location]"
            label={gettext("Source (where it is recorded)")}
            value={@draft["location"]}
          />
          <Cajetin.button :if={!@read_only} type="submit">{gettext("Send")}</Cajetin.button>
        </div>
      </.form>

      <.form
        :if={@tab == :upload}
        for={%{}}
        as={:upload}
        id="upload-form"
        phx-change="validate"
        phx-submit="upload"
        class="cj-card"
      >
        <div class="cj-pad" style="display: flex; flex-direction: column; gap: 16px">
          <div class="cj-field">
            <label for="upload_area">{gettext("Area")}</label>
            <select id="upload_area" name="upload[area]">
              <option :for={a <- @areas} value={a.id}>{a.id} — {who(a)}</option>
            </select>
          </div>
          <div class="cj-field">
            <label for="upload_doc">
              {gettext("Document (%{types}, up to 10 MB)", types: Enum.join(@extensions, ", "))}
            </label>
            <.live_file_input upload={@uploads.doc} id="upload_doc" />
          </div>
          <p :for={entry <- @uploads.doc.entries}>
            {entry.client_name}
            <span :for={err <- upload_errors(@uploads.doc, entry)} class="cj-notice cj-error">! {upload_error(
              err,
              @extensions
            )}</span>
          </p>
          <Cajetin.button :if={!@read_only} type="submit">{gettext("Send document")}</Cajetin.button>
        </div>
      </.form>

      <section :if={@imports != []} class="cj-card cj-pad">
        <h2 class="font-bold">{gettext("Your documents")}</h2>
        <ul>
          <li :for={i <- @imports}>
            {i.location} · {job_state(i.status)}
            <span :if={i.counts[:failure]} class="cj-notice cj-error">! {failure(i.counts.failure)}</span>
            <span :if={i.counts[:pages_without_text]} class="cj-label">
              · {gettext("Pages without text, not read: %{pages}",
                pages: Enum.join(i.counts.pages_without_text, ", ")
              )}
            </span>
            <span :if={i.status in [:done, :completed]} class="cj-label">
              · {gettext("%{proposed} claims, %{duplicates} already known",
                proposed: i.counts.proposed,
                duplicates: i.counts.duplicates
              )}
            </span>
            <span :if={i.counts[:joined]} class="cj-label">
              · {ngettext(
                "%{count} repetition joined to a proposal",
                "%{count} repetitions joined to a proposal",
                i.counts.joined
              )}
            </span>
          </li>
        </ul>
        <.link navigate={"/n/#{@network}/decide"}>{gettext("See what is pending →")}</.link>
      </section>
    </Layouts.net>
    """
  end

  defp who(%{write_policy: :open}), do: gettext("published at once")

  defp who(%{owner: owner}),
    do: gettext("reviewed by %{owner}", owner: Layouts.role_label([owner]))

  defp info({:published, id}, network),
    do:
      Phoenix.HTML.raw(
        "✓ #{gettext("Published. It already answers questions.")} " <>
          ~s(<a href="/n/#{network}/claims/#{id}">#{gettext("Open claim →")}</a>)
      )

  defp info({:queued, _id}, _network),
    do: "✓ " <> gettext("Sent for review: we will tell you when it is decided.")

  defp info(text, _network), do: "✓ " <> text

  defp job_state(:pending), do: pgettext("import state", "pending")
  defp job_state(:running), do: pgettext("import state", "reading")
  defp job_state(:failed), do: pgettext("import state", "failed")
  defp job_state(_), do: pgettext("import state", "read")

  defp upload_error(:too_large, _), do: gettext("The file is larger than 10 MB.")

  defp upload_error(:not_accepted, extensions),
    do: gettext("Only these files are accepted: %{types}.", types: Enum.join(extensions, ", "))

  defp upload_error(_, _), do: gettext("This file cannot be uploaded.")

  # Why an import failed, in the words of the reader (ADR-099).
  defp failure(%{code: code} = failure),
    do: Net.message(%DomainError{code: code, message: "", details: failure})

  # RP15: the one violation that is about who proposes, in the words of the reader
  defp violation(%{code: :forbidden}),
    do: gettext("your level in this area does not let you propose")

  defp violation(%{message: message}), do: message
end
