defmodule TejenteWeb.NetworkImportLive do
  @moduledoc """
  «Import network» (NI16, NI17, ADR-158), of the instance account. The package is sent by the form, whose
  script (`assets/js/network_import.js`) sends it by parts to `NetworkImportController`; the list below says
  where each import is, read again every few seconds. Nothing of a network is shown: only what the instance
  account gave and what happened. Who looks is read again on each event and each refresh.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Memberships.Application.FirstAdminStatus
  alias Tejente.Shared.Authorization
  alias TejenteWeb.{Auth, Cajetin, Format, Mail, NetworkImports}

  @permission "networks.network.import"
  @poll_ms 3_000
  @shown 20

  @impl true
  def mount(_params, session, socket) do
    socket =
      assign(socket,
        page_title: gettext("Import network"),
        read_actor: Auth.actor_reader(session),
        max: NetworkImports.max_bytes(),
        mail?: Mail.enabled?(),
        imports: [],
        joined: MapSet.new(),
        invited: nil,
        error: nil,
        info: nil
      )

    if connected?(socket), do: Process.send_after(self(), :poll, @poll_ms)
    {:ok, checked(socket, fn actor, socket -> load(socket, actor) end)}
  end

  @impl true
  def handle_info(:poll, socket) do
    Process.send_after(self(), :poll, @poll_ms)
    {:noreply, checked(socket, fn actor, socket -> load(socket, actor) end)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event(event, params, socket),
    do: {:noreply, checked(socket, &event(event, params, &1, &2))}

  # whoever may no longer import is sent away, whatever they had open
  defp checked(socket, fun) do
    actor = socket.assigns.read_actor.()

    if Authorization.allowed?(actor, @permission) do
      fun.(actor, socket)
    else
      socket
      |> put_flash(:error, gettext("You are not allowed to import networks."))
      |> redirect(to: ~p"/")
    end
  end

  defp event("cancel", %{"id" => id}, actor, socket) do
    case NetworkImports.cancel(actor, id) do
      {:ok, _} ->
        socket |> assign(info: gettext("Import cancelled."), error: nil) |> load(actor)

      {:error, error} ->
        socket |> assign(error: refusal(error), info: nil) |> load(actor)
    end
  end

  defp event("invite", %{"id" => id}, actor, socket) do
    network = Enum.find_value(socket.assigns.imports, &(&1.id == id && &1.network_id))

    case NetworkImports.invite_administrator(actor, id) do
      {:ok, sent} ->
        invited = Map.put(sent, :network, network)
        socket |> assign(invited: invited, error: nil, info: nil) |> load(actor)

      {:error, error} ->
        socket |> assign(error: refusal(error), info: nil, invited: nil) |> load(actor)
    end
  end

  defp event("reindex", %{"id" => id}, actor, socket) do
    case NetworkImports.reindex(actor, id) do
      {:ok, _} -> socket |> assign(error: nil, info: nil) |> load(actor)
      {:error, error} -> socket |> assign(error: refusal(error), info: nil) |> load(actor)
    end
  end

  # the script says a file arrived: what was shown of an earlier one no longer belongs here
  defp event("sent", _params, actor, socket),
    do: socket |> assign(invited: nil, error: nil, info: nil) |> load(actor)

  defp event(_event, _params, _actor, socket), do: socket

  defp load(socket, actor) do
    {:ok, all} = NetworkImports.list(actor)
    imports = Enum.take(all, @shown)

    joined =
      for %{state: state, network_id: network} <- imports,
          state in [:activated, :done],
          {:ok, :has_admin} <- [FirstAdminStatus.run(%{actor: actor, network: network})],
          into: MapSet.new(),
          do: network

    assign(socket, imports: imports, joined: joined)
  end

  defp refusal({:invalid_transition, state}) when state in [:running, :activated, :done],
    do: gettext("It is already being imported and cannot be cancelled.")

  defp refusal({:invalid_transition, _}), do: gettext("It had already ended.")

  defp refusal(:first_admin_not_needed),
    do:
      gettext(
        "There is no invitation to send again. Name the administrator in the list of networks."
      )

  defp refusal(:nothing_to_index), do: gettext("There is nothing left to build.")
  defp refusal({:not_found, _, _}), do: gettext("That import no longer exists.")
  defp refusal(_), do: gettext("It could not be done. Try again.")

  defp state_text(%{state: :uploading}), do: gettext("Waiting for the file")
  defp state_text(%{state: :queued}), do: gettext("Waiting for the server")

  defp state_text(%{state: :running}),
    do: gettext("Importing: nobody can use the network yet")

  defp state_text(%{state: :activated}),
    do: gettext("The network is ready. Building the search…")

  defp state_text(%{state: :done}), do: gettext("Imported")
  defp state_text(%{state: :failed}), do: gettext("It failed")
  defp state_text(%{state: :cancelled}), do: gettext("Cancelled")

  defp symbol(:done), do: "✓"
  defp symbol(:failed), do: "!"
  defp symbol(:cancelled), do: "×"
  defp symbol(_), do: "○"

  defp failure_text("invalid_package"),
    do:
      gettext(
        "The file is not a package that can be imported: it may be damaged, changed or of a newer version. Export it again."
      )

  defp failure_text("newer_format"),
    do:
      gettext(
        "The file is of a newer version of Tejente than this one. Update this server and send it again."
      )

  defp failure_text("older_format"),
    do:
      gettext(
        "The file is of a format this Tejente no longer takes. Import it into an earlier version of Tejente, export the network there and bring that file."
      )

  defp failure_text("damaged_file"),
    do:
      gettext(
        "The file is damaged, cut or changed: nothing was imported. Download it again, or export the network again."
      )

  defp failure_text("password_attempts"),
    do: gettext("Too many wrong passwords: the file was removed. Send it again to try once more.")

  defp failure_text("password_required"),
    do:
      gettext(
        "The password could no longer be used, so nothing was imported. Send the file again and write it."
      )

  defp failure_text("unsupported_protection"),
    do:
      gettext(
        "The file is protected in a way this Tejente does not take. Update this server, or export the network again."
      )

  defp failure_text("no_space"),
    do:
      gettext(
        "The server has no room to open the file. Ask whoever runs this Tejente to free space, then send it again."
      )

  defp failure_text("network_id_taken"),
    do:
      gettext(
        "The address of the network is already used here, perhaps by a deleted one. Send the file again with another address."
      )

  defp failure_text("invalid_network_id"),
    do:
      gettext(
        "The address of the network in the file is not valid here. Send the file again with another one."
      )

  defp failure_text("account_not_eligible"),
    do:
      gettext(
        "That e-mail is now of an account that runs this Tejente. Send the file again with another one."
      )

  defp failure_text("incomplete"),
    do: gettext("Not everything arrived. Nothing was left: send the file again.")

  defp failure_text("network_deleted"),
    do:
      gettext(
        "The network was deleted while it was being imported. It cannot be recovered from here."
      )

  defp failure_text("interrupted"),
    do: gettext("The server stopped while importing. Nothing was left: send the file again.")

  defp failure_text(_),
    do:
      gettext(
        "It could not be imported and nothing was left. Send the file again; if it fails again, give the detail to whoever runs this Tejente."
      )

  defp unindexed("indexing_failed"),
    do: gettext("The search could not be built: the network works, and finds less.")

  defp unindexed("no_model"),
    do:
      gettext(
        "There is no AI model here: search finds by words. Build it again once there is one."
      )

  defp unindexed(_), do: nil

  # What a refusal kept, said in the reader's language: nil when it has no words for it, and then nothing of it
  # is shown. The sentence stays on the job, for whoever runs the server.
  defp detail(nil), do: nil

  defp detail(text) do
    case Regex.run(~r/\A([a-z_]+)(?: (\S+))?\z/, text) do
      [_, code] -> refused_words(code)
      [_, code, path] -> at(path, refused_words(code))
      nil -> sentence(text)
    end
  end

  @collection "((?:knowledge|networks)\\.[a-z_]+(?:\\.[a-z_]+)?)"

  defp sentence(text) do
    cond do
      # the kind of a crash, as the server's log names it
      text =~ ~r/\A[A-Z][A-Za-z0-9_.]*\z/ ->
        text

      place = found(~r/\A#{@collection} names something/, text) ->
        at(place, gettext("it names something the package has not"))

      place = found(~r/\A#{@collection} gives an id twice/, text) ->
        at(place, gettext("an identifier is repeated"))

      text =~ ~r/(names|has) a content, which/ ->
        gettext("a file the package names is missing")

      text =~ ~r/\Aa content could not be stored/ ->
        gettext("a file could not be stored")

      place = found(~r/\A#{@collection}: /, text) ->
        at(place, gettext("it could not be written"))

      place = found(~r/#{@collection}/, text) ->
        at(place, gettext("one of its rows is not right"))

      true ->
        nil
    end
  end

  defp found(pattern, text) do
    case Regex.run(pattern, text) do
      [_, place] -> place
      nil -> nil
    end
  end

  defp at(_path, nil), do: nil
  defp at(path, words), do: "#{path}: #{words}"

  defp refused_words("bad_line"), do: gettext("a line of it cannot be read")
  defp refused_words("line_too_long"), do: gettext("a line of it is too long")
  defp refused_words("count_mismatch"), do: gettext("it has not the lines the package says")
  defp refused_words("missing_entry"), do: gettext("it is missing")
  defp refused_words("unexpected_entry"), do: gettext("the package holds something it should not")
  defp refused_words("newer_format"), do: gettext("it is of a newer version of Tejente")
  defp refused_words("unknown_collection"), do: gettext("it is of a newer version of Tejente")
  defp refused_words("bad_manifest"), do: gettext("the list of its contents is not right")

  defp refused_words(code) when code in ~w(hash_mismatch size_mismatch corrupt truncated),
    do: gettext("the content is damaged or changed")

  defp refused_words(code) when code in ~w(not_a_package unreadable header_mismatch),
    do: gettext("it is not a package of Tejente")

  defp refused_words(_code), do: nil

  defp ended(imports) do
    imports
    |> Enum.filter(&(&1.state in [:activated, :done, :failed, :cancelled]))
    |> Enum.map_join(" ", & &1.id)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.instance flash={@flash} active={:networks} width={:wide} {header_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/admin/networks"}>{gettext("← Networks of the instance")}</.link>
      </p>
      <Cajetin.page_header
        title={gettext("Import network")}
        intro={
          gettext(
            "Brings in a network exported from a Tejente, as a new one. You give the e-mail of its administrator and get no access to it."
          )
        }
      />
      <Cajetin.notice id="trust" kind={:warn}>
        ! {gettext(
          "Only import a file that comes from somebody you trust: its workflows and skills are instructions for agents."
        )}
      </Cajetin.notice>
      <Cajetin.notice :if={!@mail?} id="no-mail">
        {gettext(
          "Mail is not configured here: once it is imported, press «Invite the administrator again» to get the link of the invitation."
        )}
      </Cajetin.notice>
      <div id="import-messages" aria-live="polite">
        <Cajetin.notice :if={@info} id="import-info" kind={:ok}>✓ {@info}</Cajetin.notice>
        <Cajetin.notice :if={@error} id="import-error" kind={:error}>! {@error}</Cajetin.notice>
      </div>

      <form
        id="import-upload"
        class="cj-card cj-pad cj-stack"
        phx-hook="NetworkImport"
        phx-update="ignore"
        novalidate
        data-max={@max}
        data-taken={to_string(taken?(@imports))}
        data-ended={ended(@imports)}
        data-expired={gettext("Your session has ended. Reload the page and sign in.")}
        data-choose={gettext("Choose the file of the export.")}
        data-too-large={
          gettext("The file is larger than the %{size} this Tejente takes.", size: Format.bytes(@max))
        }
        data-sending={gettext("Uploading: {percent}%. Keep this page open.")}
        data-waiting={gettext("The connection was lost. Trying again…")}
        data-sent={gettext("The file arrived. The import goes on by itself.")}
        data-already={gettext("That file was already sent. Look at it below.")}
        data-stopped={gettext("Upload stopped. Press the button again to go on.")}
        data-failed={gettext("The file could not be sent. Try again.")}
        data-protected={gettext("This file has a password. Write it.")}
        data-need-password={gettext("Write the password of the file.")}
      >
        <p class="cj-small">
          {gettext("Up to %{size}. A suspended network arrives active.", size: Format.bytes(@max))}
        </p>
        <div class="cj-field">
          <label for="import-file">{gettext("File of the export (.zip or .tejente)")}</label>
          <input
            id="import-file"
            data-role="file"
            type="file"
            accept=".zip,.tejente,application/zip"
          />
          <div id="import-file-error" class="cj-notice cj-error" role="alert" hidden></div>
        </div>
        <div class="cj-field" data-role="password-row" hidden>
          <label for="import-password">{gettext("Password of the file")}</label>
          <input id="import-password" data-role="password" type="password" autocomplete="off" />
          <div id="import-password-error" class="cj-notice cj-error" role="alert" hidden></div>
        </div>
        <div class="cj-field">
          <label for="import-email">{gettext("E-mail of its administrator")}</label>
          <input id="import-email" data-role="email" type="email" autocomplete="off" />
          <div id="import-email-error" class="cj-notice cj-error" role="alert" hidden></div>
        </div>
        <div class="cj-field" data-role="address-row" hidden>
          <label for="import-address">
            {gettext("Another address for the network (lowercase letters and hyphens)")}
          </label>
          <input id="import-address" data-role="address" autocomplete="off" />
          <div id="import-address-error" class="cj-notice cj-error" role="alert" hidden></div>
        </div>
        <div data-role="progress" hidden>
          <progress
            class="cj-progress"
            data-role="bar"
            style="width: 100%"
            aria-label={gettext("Progress of the upload")}
          ></progress>
        </div>
        <p data-role="text" role="status" aria-live="polite"></p>
        <div class="cj-actions">
          <button type="submit" class="cj-btn" data-role="send">{gettext("Import")}</button>
          <button type="button" class="cj-btn cj-btn-quiet" data-role="stop" hidden>
            {gettext("Stop the upload")}
          </button>
        </div>
      </form>

      <div id="invited-region" aria-live="polite">
        <section :if={@invited} id="invited" class="cj-card cj-pad cj-stack">
          <%= case @invited.mail do %>
            <% :sent -> %>
              <Cajetin.notice kind={:ok}>
                ✓ {gettext("We have e-mailed the invitation to %{email} for the network %{network}.",
                  email: @invited.email,
                  network: @invited.network
                )}
              </Cajetin.notice>
            <% :failed -> %>
              <Cajetin.notice kind={:error}>
                ! {gettext(
                  "The e-mail to %{email} for the network %{network} could not be sent. Try again.",
                  email: @invited.email,
                  network: @invited.network
                )}
              </Cajetin.notice>
            <% :unavailable -> %>
              <Cajetin.notice>
                ! {gettext(
                  "Mail is not configured: pass the link of the network %{network} to %{email} yourself.",
                  email: @invited.email,
                  network: @invited.network
                )}
              </Cajetin.notice>
              <div class="cj-field">
                <label for="invited_link">{gettext("Invitation link (shown once)")}</label>
                <input id="invited_link" readonly value={@invited.link} />
              </div>
          <% end %>
        </section>
      </div>

      <h2 :if={@imports != []} id="imports-title" class="font-bold">{gettext("Imports")}</h2>
      <div id="imports-region" aria-live="polite">
        <ul
          :if={@imports != []}
          id="imports"
          class="cj-checks cj-card"
          aria-labelledby="imports-title"
        >
          <li :for={job <- @imports} id={"import-#{job.id}"} style="flex-wrap: wrap">
            <div class="cj-check-body" style="min-width: 0; overflow-wrap: anywhere">
              <strong>{symbol(job.state)} {state_text(job)}</strong>
              <span class="cj-small">
                {Enum.join(
                  Enum.reject(
                    [job.network_id, job.email, Format.datetime(job.inserted_at)],
                    &(&1 in [nil, ""])
                  ),
                  " · "
                )}
              </span>
              <span :if={job.state == :failed} class="cj-small">{failure_text(job.failure)}</span>
              <span :if={job.state == :failed and detail(job.detail)} class="cj-small cj-muted">
                {gettext("Detail: %{detail}", detail: detail(job.detail))}
              </span>
              <span :if={job.state == :done and unindexed(job.detail)} class="cj-small">
                {unindexed(job.detail)}
              </span>
            </div>
            <div class="cj-actions">
              <button
                :if={job.state in [:uploading, :queued]}
                type="button"
                class="cj-btn cj-btn-quiet"
                phx-click="cancel"
                phx-value-id={job.id}
                phx-disable-with={gettext("Cancelling…")}
              >
                {gettext("Cancel")}
              </button>
              <button
                :if={job.state in [:activated, :done] and !MapSet.member?(@joined, job.network_id)}
                type="button"
                class="cj-btn cj-btn-quiet"
                phx-click="invite"
                phx-value-id={job.id}
                phx-disable-with={gettext("Inviting…")}
              >
                {gettext("Invite the administrator again")}
              </button>
              <button
                :if={job.state == :done and unindexed(job.detail) != nil}
                type="button"
                class="cj-btn cj-btn-quiet"
                phx-click="reindex"
                phx-value-id={job.id}
              >
                {gettext("Build the search again")}
              </button>
            </div>
          </li>
        </ul>
      </div>
    </Layouts.instance>
    """
  end

  # the last one that ended asked for another address
  defp taken?(imports) do
    case Enum.find(imports, &(&1.state in [:done, :failed])) do
      %{state: :failed, failure: failure} -> failure in ["network_id_taken", "invalid_network_id"]
      _ -> false
    end
  end
end
