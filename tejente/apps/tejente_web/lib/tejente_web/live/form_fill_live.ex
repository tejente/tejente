defmodule TejenteWeb.FormFillLive do
  @moduledoc """
  The page to fill in a form (FM27, FM28), at the fixed address `/n/:network/forms/:id`, for any member of
  the network. It shows the name, the description, the privacy text and the fields of the published version
  and nothing else: not the area nor what others sent. A form that takes nothing and one that does not exist
  draw the same page.

  What is typed travels and is kept under `form_data`, which the logs filter (FM32). No call that handles it
  may crash the process: the report of a crash would carry it.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Forms.Application.{Open, Submit}
  alias TejenteWeb.{Cajetin, Format, FormFields, FormInput, Net, NetScope, Typed}

  require Logger

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(form_id: id, form: nil, connected?: connected?(socket))
     |> blank()
     |> load()}
  end

  defp blank(socket),
    do:
      assign(socket,
        typed: %Typed{},
        errors: %{},
        notice: nil,
        changed: false,
        sent: nil,
        nonce: Net.request_id()
      )

  # the form as it is now; what was typed stays where it still fits
  defp load(socket) do
    case Net.run(socket, :work_read, &Open.run/3, %{id: socket.assigns.form_id}) do
      {:ok, form} -> socket |> changed(form) |> assign(form: form, page_title: form.name)
      {:error, _} -> closed(socket)
    end
  end

  # the last fields seen stay, to compare with when it takes submissions again
  defp closed(socket),
    do: assign(socket, open?: false, page_title: gettext("Form"))

  defp changed(%{assigns: %{form: %{version: old} = before}} = socket, %{version: new} = form)
       when old != new do
    typed = FormInput.keep(before.fields, form.fields, socket.assigns.typed.values)
    assign(socket, typed: %Typed{values: typed}, errors: %{}, changed: true, open?: true)
  end

  defp changed(socket, _form), do: assign(socket, open?: true)

  # ---------------------------------------------------------------- events

  @impl true
  def handle_event("change", params, %{assigns: %{open?: true, sent: nil}} = socket),
    do: safely(socket, &check(&1, params), & &1)

  def handle_event("send", params, %{assigns: %{open?: true, sent: nil}} = socket) do
    socket = assign(socket, typed: typed(socket, params), notice: nil)

    # the browser had not drawn the version the page holds by now: it is said, and nothing is sent
    if stale?(socket, params),
      do: {:noreply, assign(socket, changed: true)},
      else: safely(socket, &send_again/1, &failed/1)
  end

  def handle_event("again", _params, socket), do: safely(socket, &start_over/1, & &1)

  # a second send of what was already received, or anything after the form closed
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp check(socket, params) do
    socket = recovered(socket, params)
    typed = typed(socket, params)
    {_, problems} = FormInput.read(socket.assigns.form.fields, typed.values)
    # an error goes away once its field is right; no new one appears while typing
    errors = Map.filter(socket.assigns.errors, fn {key, _} -> Map.has_key?(problems, key) end)
    assign(socket, typed: typed, errors: errors)
  end

  # who is no longer a member gets no name nor fields
  defp start_over(socket) do
    case NetScope.reload(socket) do
      {:ok, socket} -> socket |> blank() |> assign(form: nil) |> load()
      {:gone, socket} -> socket
    end
  end

  # with the configuration of the network as it is now
  defp send_again(socket) do
    case NetScope.reload(socket) do
      {:ok, socket} -> send_data(socket)
      {:gone, socket} -> socket
    end
  end

  # the name of a failure and no more: its message and stack could hold what was typed
  defp safely(socket, act, otherwise) do
    {:noreply, act.(socket)}
  rescue
    error ->
      Logger.error("web form failed (#{inspect(error.__struct__)})")
      {:noreply, otherwise.(socket)}
  catch
    kind, _ ->
      Logger.error("web form failed (#{kind})")
      {:noreply, otherwise.(socket)}
  end

  defp stale?(socket, %{"version" => seen}) when is_binary(seen),
    do: seen != to_string(socket.assigns.form.version)

  defp stale?(_socket, _params), do: false

  # only text, of the fields the form has
  defp typed(socket, %{"form_data" => %{} = typed}) do
    values =
      for %{key: key} <- socket.assigns.form.fields,
          value = typed[key],
          is_binary(value),
          into: %{},
          do: {key, value}

    %Typed{values: values}
  end

  defp typed(socket, _params), do: socket.assigns.typed

  # After a reconnection the browser sends back what it had: the request keeps its id, so it is still sent
  # once, and a version published meanwhile is said
  defp recovered(socket, params) do
    socket =
      case params["request"] do
        "web-" <> rest when byte_size(rest) <= 40 -> assign(socket, nonce: params["request"])
        _ -> socket
      end

    if stale?(socket, params), do: assign(socket, changed: true), else: socket
  end

  defp send_data(socket) do
    %{form: form, typed: %{values: typed}} = socket.assigns

    case FormInput.read(form.fields, typed) do
      {data, problems} when problems == %{} -> submit(socket, data)
      {_, problems} -> wrong(socket, problems)
    end
  end

  defp submit(socket, data) do
    %{form: form, form_id: id, nonce: nonce, member: member} = socket.assigns

    # by who sends and by form: the same id on another form is another request (FM27)
    cmd = %{
      id: id,
      data: data,
      version: form.version,
      request_id: "#{member.id}:web:#{id}:#{nonce}"
    }

    web = fn deps, actor, cmd -> Submit.run(deps, actor, cmd, %{origin: :web}) end

    case Net.write(socket, :work_write, web, cmd) do
      {:ok, sent} -> assign(socket, sent: sent.submission_id, typed: %Typed{}, errors: %{})
      {:error, error} -> refused(socket, error)
    end
  end

  defp failed(socket),
    do:
      assign(socket,
        notice: gettext("It could not be sent. What you wrote is still here: try again.")
      )

  defp refused(socket, %{code: :form_changed}), do: load(socket)

  defp refused(socket, %{code: code}) when code in [:not_found, :form_not_open, :area_retiring],
    do: closed(socket)

  defp refused(socket, %{code: :forbidden_data, details: %{field: key}}) do
    message = gettext("It holds data that this form does not take. Remove it and send again.")

    socket
    |> assign(errors: %{key => message})
    |> focus(key)
  end

  defp refused(socket, %{code: :daily_limit_reached}) do
    tomorrow = DateTime.new!(Date.add(Date.utc_today(), 1), ~T[00:00:00], "Etc/UTC")

    assign(socket,
      notice:
        gettext("This form takes no more submissions until %{when} UTC.",
          when: Format.datetime(tomorrow)
        )
    )
  end

  defp refused(socket, %{code: :invalid_input}),
    do:
      assign(socket,
        notice: gettext("What you wrote is too large. Shorten the longest texts and send again.")
      )

  defp refused(socket, error), do: assign(socket, notice: Net.message(error))

  defp wrong(socket, problems) do
    fields = socket.assigns.form.fields

    errors =
      for field <- fields, problem = problems[field.key], into: %{} do
        {field.key, FormFields.message(field, problem)}
      end

    socket
    |> assign(errors: errors)
    |> focus(Enum.find(fields, &errors[&1.key]).key)
  end

  defp focus(socket, key), do: push_event(socket, "focus", %{id: FormFields.dom_id(key)})

  # ---------------------------------------------------------------- what changes elsewhere

  @impl true
  def handle_info({kind, _}, socket) when kind in [:network_changed, :domain_event],
    do: safely(socket, &refresh/1, & &1)

  def handle_info(_message, socket), do: {:noreply, socket}

  defp refresh(socket) do
    case NetScope.reload(socket) do
      {:ok, %{assigns: %{sent: nil}} = socket} -> load(socket)
      {_, socket} -> socket
    end
  end

  # ---------------------------------------------------------------- render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:forms} {net_assigns(assigns)}>
      <div class="cj-form-page">
        <%= cond do %>
          <% @sent -> %>
            <.received reference={@sent} />
          <% @open? -> %>
            <.fill {assigns} />
          <% true -> %>
            <h1 class="cj-page-title">{gettext("Form")}</h1>
            <Cajetin.empty>
              <p id="form-closed" role="status">{gettext("This form takes nothing now.")}</p>
            </Cajetin.empty>
        <% end %>
      </div>
    </Layouts.net>
    """
  end

  defp received(assigns) do
    ~H"""
    <h1 id="form-received" class="cj-page-title" tabindex="-1" phx-mounted={JS.focus()}>
      {gettext("It was received")}
    </h1>
    <div class="cj-card cj-pad cj-stack">
      <p>{gettext("Keep this reference if you need to ask about it:")}</p>
      <p id="form-reference" class="cj-form-text"><code>{@reference}</code></p>
      <div class="cj-actions">
        <button type="button" id="form-again" class="cj-btn" phx-click="again">
          {gettext("Send another")}
        </button>
      </div>
    </div>
    """
  end

  defp fill(assigns) do
    ~H"""
    <header class="cj-form-head">
      <h1 class="cj-page-title cj-form-text">{@form.name}</h1>
      <p :if={@form[:description]} id="form-description" class="cj-page-intro cj-form-text">
        <span class="cj-form-lines">{@form.description}</span>
      </p>
    </header>
    <Cajetin.notice :if={@changed} id="form-changed" kind={:warn}>
      ! {gettext("The form changed while you were filling it in. Check your answers before sending.")}
    </Cajetin.notice>
    <Cajetin.notice :if={@notice} id="form-notice" kind={:error}>! {@notice}</Cajetin.notice>
    <form
      id="form-fill"
      class="cj-card cj-pad cj-stack"
      phx-change="change"
      phx-submit="send"
      novalidate
      autocomplete="off"
    >
      <input type="hidden" name="request" value={@nonce} />
      <input type="hidden" name="version" value={@form.version} />
      <FormFields.input
        :for={field <- @form.fields}
        field={field}
        value={@typed.values[field.key]}
        error={@errors[field.key]}
      />
      <p :if={@form[:privacy]} id="form-privacy" class="cj-small cj-form-text">
        <span class="cj-form-lines">{@form.privacy}</span>
      </p>
      <div class="cj-actions">
        <button
          type="submit"
          class="cj-btn"
          phx-disable-with={gettext("Sending…")}
          disabled={@read_only or not @connected?}
        >
          {gettext("Send")}
        </button>
      </div>
    </form>
    """
  end
end
