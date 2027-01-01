defmodule TejenteWeb.NetworkExportLive do
  @moduledoc """
  Settings > Export network (NX16-NX18, ADR-157), for the administrators of a network: ask for its whole
  export, follow it, download it and remove it. What there is comes from the store each time, so it is the same
  after leaving the page, and every use case reads the administrator again. While one is prepared the page
  asks how it goes.

  A password may be chosen for it (NX19, ADR-160). It comes in the event that asks, is never assigned nor sent
  back, and whatever fails while it is at hand says only its kind (NX21): a crash report of this process would
  otherwise print the event.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Exports.Application.{Remove, Request, Status}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Shared.Domain.PackagePassword
  alias TejenteWeb.{Cajetin, Format, Net}

  require Logger

  @poll_ms 2_000
  # the detail of a failure may hold text of the network
  @detail_length 200

  @impl true
  def mount(_params, _session, socket) do
    socket =
      assign(socket,
        page_title: gettext("Export network"),
        exports: [],
        info: nil,
        error: nil,
        password_error: nil,
        confirmation_error: nil,
        timer: nil
      )

    {:ok, load(socket)}
  end

  @impl true
  def handle_event("request", params, socket) do
    {:noreply, request(socket, params["export"])}
  rescue
    error -> {:noreply, not_asked(socket, inspect(error.__struct__))}
  catch
    kind, _ -> {:noreply, not_asked(socket, to_string(kind))}
  end

  def handle_event("remove", %{"id" => id}, socket) when is_binary(id) do
    case Remove.run(socket.assigns.deps, socket.assigns.current_actor, id) do
      {:ok, _} ->
        socket = assign(socket, info: gettext("Export removed."), error: nil)
        {:noreply, load(socket)}

      {:error, error} ->
        {:noreply, socket |> load() |> refused(error)}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info(:poll, socket), do: {:noreply, socket |> assign(timer: nil) |> load()}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp request(socket, form) do
    socket = assign(socket, info: nil, error: nil, password_error: nil, confirmation_error: nil)

    case password(form) do
      {:ok, password} -> ask(socket, password)
      {:error, field, message} -> wrong(socket, field, message)
    end
  end

  # the two fields of the form: both empty is no password
  defp password(%{"password" => password, "password_confirmation" => again})
       when is_binary(password) and is_binary(again) do
    case {password, again} do
      {"", ""} -> {:ok, nil}
      {same, same} -> {:ok, same}
      _ -> {:error, :confirmation, gettext("The two passwords are not the same.")}
    end
  end

  defp password(_), do: {:ok, nil}

  defp ask(socket, password) do
    case Request.run(socket.assigns.deps, socket.assigns.current_actor, password) do
      {:ok, _} ->
        load(socket)

      # the other one is shown with what was said of this one
      {:error, %DomainError{code: :password_in_progress} = error} ->
        socket |> load() |> refused(error)

      {:error, error} ->
        refused(socket, error)
    end
  end

  defp not_asked(socket, why) do
    Logger.error("export not asked: #{why}")
    assign(socket, error: gettext("It could not be done. Try again."), info: nil)
  end

  defp wrong(socket, field, message) do
    {assign_name, id} =
      case field do
        :password -> {:password_error, "export-password"}
        :confirmation -> {:confirmation_error, "export-password-confirmation"}
      end

    socket |> assign(assign_name, message) |> push_event("focus", %{id: id})
  end

  defp load(socket) do
    case Status.run(socket.assigns.deps, socket.assigns.current_actor) do
      {:ok, exports} -> socket |> assign(exports: exports) |> poll()
      {:error, error} -> refused(socket, error)
    end
  end

  defp poll(socket) do
    if connected?(socket) and socket.assigns.timer == nil and
         Enum.any?(socket.assigns.exports, &(&1.state == :preparing)),
       do: assign(socket, timer: Process.send_after(self(), :poll, @poll_ms)),
       else: socket
  end

  # no longer theirs to administer: away, as the other pages of the administrators
  defp refused(socket, %DomainError{code: :forbidden}) do
    socket
    |> put_flash(
      :error,
      dgettext("errors", "Only the administrators of the network can enter there.")
    )
    |> redirect(to: ~p"/n/#{socket.assigns.network}")
  end

  defp refused(socket, %DomainError{code: :password_too_short}),
    do:
      wrong(
        socket,
        :password,
        gettext("Use at least %{count} characters.", count: PackagePassword.min_length())
      )

  defp refused(socket, %DomainError{code: code})
       when code in [:password_too_long, :password_invalid],
       do:
         wrong(
           socket,
           :password,
           gettext("Use at most %{count} characters.", count: PackagePassword.max_length())
         )

  defp refused(socket, %DomainError{code: :password_in_progress}),
    do:
      assign(socket,
        error:
          gettext(
            "Another export is already being prepared and your password was not used. Ask again once it ends."
          ),
        info: nil
      )

  defp refused(socket, %DomainError{code: :exports_off}),
    do: assign(socket, error: exports_off(), info: nil)

  defp refused(socket, %DomainError{code: :not_found}),
    do: assign(socket, error: gettext("That export no longer exists."), info: nil)

  defp refused(socket, error), do: assign(socket, error: Net.message(error), info: nil)

  defp exports_off,
    do:
      gettext(
        "This server prepares no exports: its background jobs are off (TEJENTE_JOBS_INTERVAL=0). Ask whoever runs it."
      )

  defp step_text(%{"step" => "rows"}), do: gettext("Reading the network…")

  defp step_text(%{"step" => "files", "done" => done, "total" => total}),
    do: gettext("Copying the files: %{done} of %{total}", done: done, total: total)

  defp step_text(%{"step" => "storing"}), do: gettext("Sealing the package…")
  defp step_text(_), do: gettext("Waiting for the server to start…")

  defp failure_text("interrupted"),
    do: gettext("The server stopped several times while preparing it. Ask for it again.")

  defp failure_text("no_space"),
    do:
      gettext(
        "The server has no room for it. Ask whoever runs this Tejente to free space, then ask again."
      )

  defp failure_text("vault_unavailable"),
    do: gettext("The place where files are kept did not answer. Ask again in a while.")

  defp failure_text("file_unreadable"),
    do:
      gettext(
        "A document could not be read, so no package was made. Retire it or ask whoever runs this Tejente."
      )

  defp failure_text("too_large"),
    do: gettext("The network is too large for one package. Ask whoever runs this Tejente.")

  defp failure_text("too_slow"),
    do: gettext("Reading the network took too long. Ask again at a quieter time.")

  defp failure_text("protection_lost"),
    do:
      gettext(
        "The password could no longer be applied, so no file was made. Ask for it again and write the password."
      )

  defp failure_text("network_changed"),
    do:
      gettext(
        "The areas or roles kept changing while it was read. Ask again when nobody is changing them."
      )

  defp failure_text(_),
    do:
      gettext(
        "It could not be prepared. Ask again; if it fails again, give the detail to whoever runs this Tejente."
      )

  defp short(detail), do: String.slice(detail, 0, @detail_length)

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        preparing: Enum.find(assigns.exports, &(&1.state == :preparing)),
        ready: Enum.find(assigns.exports, &(&1.state == :ready)),
        failed: Enum.find(assigns.exports, &(&1.state == :failed)),
        expired?: Enum.any?(assigns.exports, &(&1.state == :expired)),
        off?: assigns.deps.exports_off
      )

    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/n/#{@network}/settings"}>{gettext("← Settings")}</.link>
      </p>
      <Cajetin.page_header
        title={gettext("Export network")}
        intro={
          gettext(
            "A file with everything in this network, to keep it or to move it to another Tejente."
          )
        }
      />

      <div id="export-messages" aria-live="polite">
        <Cajetin.notice :if={@info} id="export-info" kind={:ok}>✓ {@info}</Cajetin.notice>
        <Cajetin.notice :if={@error} id="export-error" kind={:error}>! {@error}</Cajetin.notice>
      </div>

      <section class="cj-card cj-pad cj-stack" aria-labelledby="export-holds">
        <h2 id="export-holds" class="font-bold">{gettext("What it holds")}</h2>
        <p>
          {gettext(
            "Claims, documents with their files, works, cases, workflows, members with their e-mails and the settings: also what you cannot see. Passwords, keys and secrets are not in it."
          )}
        </p>
        <p>
          {gettext(
            "The other administrators are told by e-mail. Without a password, whoever has the file can read all of it. It is removed seven days after it is ready."
          )}
        </p>
      </section>

      <div id="export-progress" role="status" aria-live="polite" class="cj-stack">
        <section :if={@preparing} class="cj-card cj-pad cj-stack">
          <p class="font-bold">{gettext("Preparing the export")}</p>
          <p :if={@preparing.protected?}>{gettext("It is being made with a password.")}</p>
          <p>{step_text(@preparing.progress)}</p>
          <progress
            class="cj-progress"
            aria-label={gettext("Progress of the export")}
            style="width: 100%"
            {bar(@preparing.progress)}
          ></progress>
          <p class="cj-small">
            {gettext("You can leave this page: it goes on by itself.")}
          </p>
          <div class="cj-actions">
            <button
              id="export-stop"
              type="button"
              class="cj-btn cj-btn-quiet"
              phx-click="remove"
              phx-value-id={@preparing.id}
              phx-disable-with={gettext("Removing…")}
            >
              {gettext("Stop it")}
            </button>
          </div>
        </section>
        <section :if={@ready} class="cj-card cj-pad cj-stack">
          <p class="font-bold">✓ {gettext("The export is ready")}</p>
          <p>
            {gettext("%{size}. It is removed on %{day}.",
              size: Format.bytes(@ready.size),
              day: Format.date(@ready.expires_at)
            )}
          </p>
          <p :if={@ready.protected?} id="export-protected">
            {gettext(
              "Protected with a password: it is needed to open or import the file, and nobody can recover it."
            )}
          </p>
          <p :if={!@ready.protected?} id="export-open">
            {gettext("It has no password: whoever has the file can read all of it.")}
          </p>
          <div class="cj-actions">
            <a
              id="export-download"
              class="cj-btn"
              href={~p"/n/#{@network}/exports/#{@ready.id}/download"}
              download
            >
              {gettext("Download")}
            </a>
            <button
              id="export-remove"
              type="button"
              class="cj-btn cj-btn-quiet"
              phx-click="remove"
              phx-value-id={@ready.id}
              phx-disable-with={gettext("Removing…")}
              data-confirm={gettext("Remove this export? It cannot be downloaded afterwards.")}
            >
              {gettext("Remove it")}
            </button>
          </div>
        </section>
      </div>

      <div :if={@failed} id="export-failed" class="cj-notice cj-error" role="alert">
        <p>! {failure_text(@failed.failure)}</p>
        <p :if={@failed.failure_detail} class="cj-small" style="overflow-wrap: anywhere">
          {gettext("Detail: %{detail}", detail: short(@failed.failure_detail))}
        </p>
      </div>

      <p :if={@expired? and !@ready and !@preparing} id="export-expired" class="cj-small">
        {gettext("The last export was removed after its seven days.")}
      </p>

      <Cajetin.notice :if={@off?} id="export-off" kind={:warn}>! {exports_off()}</Cajetin.notice>

      <form
        :if={!@preparing and !@off?}
        id="export-form"
        method="post"
        class="cj-card cj-pad cj-stack"
        phx-submit="request"
        novalidate
      >
        <p id="export-password-hint">
          {gettext(
            "A password is optional. Without one the download is a normal zip. With one it is a file that only opens with it: if it is lost, nobody can open the file, not even Tejente. Use at least %{count} characters.",
            count: PackagePassword.min_length()
          )}
        </p>
        <Cajetin.field
          id="export-password"
          name="export[password]"
          type="password"
          label={gettext("Password (optional)")}
          error={@password_error}
          describedby="export-password-hint"
          autocomplete="new-password"
        />
        <Cajetin.field
          id="export-password-confirmation"
          name="export[password_confirmation]"
          type="password"
          label={gettext("Repeat the password")}
          error={@confirmation_error}
          autocomplete="new-password"
        />
        <div class="cj-actions">
          <button
            id="export-request"
            type="submit"
            class="cj-btn"
            phx-disable-with={gettext("Asking…")}
          >
            {if @ready, do: gettext("Make another"), else: gettext("Export network")}
          </button>
        </div>
      </form>
    </Layouts.net>
    """
  end

  # with no total yet the bar says only that it is going on
  defp bar(%{"step" => "files", "done" => done, "total" => total}) when total > 0,
    do: %{value: done, max: total}

  defp bar(_), do: %{}
end
