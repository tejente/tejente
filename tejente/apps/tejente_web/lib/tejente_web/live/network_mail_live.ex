defmodule TejenteWeb.NetworkMailLive do
  @moduledoc """
  The mail of a network (ML6, ADR-118), for its administrators: whether it uses its own, the one of the instance
  or none, why its own last failed, and the form. «Test and save» sends a mail to the address of the
  administrator and saves only if the server accepts it. The secret is never shown: the field is always empty,
  and it is not kept in the state of the page. Each use case checks the admin flag again.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Settings.Application.{GetNetworkMail, RemoveNetworkMail, SaveNetworkMail}
  alias TejenteWeb.{Cajetin, Format, Mail, Setup}
  alias TejenteWeb.Mail.{NetworkMail, Smtp, TestLimit, TestMail}
  alias TejenteWeb.OAuth.Pilot

  @tests_per_hour 10
  @fields ~w(provider from host port encryption username)

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(
        page_title: gettext("E-mail"),
        instance: Mail.enabled?(),
        oauth: Pilot.enabled?(socket.assigns.network),
        recipient: Setup.email(socket.assigns.current_actor),
        sending: false,
        info: nil,
        error: nil,
        version: 0
      )
      |> assign(mail: nil)
      |> load()

    {:ok, assign(socket, form: form_of(socket.assigns.mail))}
  end

  # no longer theirs to administer (demoted or removed with the page open, or the network gone): away, as the
  # other pages of the administrators of a network
  defp load(socket) do
    case GetNetworkMail.run(base(socket)) do
      {:ok, mail} ->
        assign(socket, mail: mail)

      {:error, _} ->
        socket
        |> put_flash(
          :error,
          dgettext("errors", "Only the administrators of the network can enter there.")
        )
        |> redirect(to: ~p"/n/#{socket.assigns.network}")
    end
  end

  defp base(socket), do: %{actor: socket.assigns.current_actor, network: socket.assigns.network}

  defp form_of(nil),
    do: %{
      "provider" => "smtp",
      "from" => "",
      "host" => "",
      "port" => "587",
      "encryption" => "starttls",
      "username" => ""
    }

  defp form_of(mail) do
    blank = form_of(nil)

    Map.new(@fields, fn field ->
      value = Map.get(mail, String.to_existing_atom(field))
      {field, if(value, do: to_string(value), else: blank[field])}
    end)
  end

  defp written(socket, params),
    do: Map.merge(socket.assigns.form, Map.take(params, @fields))

  @impl true
  def handle_event("change", %{"mail" => params}, socket),
    do: {:noreply, assign(socket, form: written(socket, params))}

  def handle_event("save", _params, %{assigns: %{sending: true}} = socket), do: {:noreply, socket}

  def handle_event("save", %{"mail" => params}, socket) do
    form = written(socket, params)
    socket = assign(socket, form: form, info: nil, error: nil)

    case Smtp.Message.sender(String.trim(form["from"])) do
      {:ok, _} -> {:noreply, test_and_save(socket, form, params["secret_value"])}
      :error -> {:noreply, assign(socket, error: describe({:invalid, nil, :from}, form))}
    end
  end

  def handle_event("stop", _params, socket) do
    case RemoveNetworkMail.run(base(socket)) do
      :ok ->
        socket = socket |> load() |> assign(info: gettext("Removed."), error: nil)
        {:noreply, assign(socket, form: form_of(nil), version: socket.assigns.version + 1)}

      {:error, error} ->
        {:noreply, assign(socket, error: describe(error, socket.assigns.form), info: nil)}
    end
  end

  # the message is written here, in the language of the page; the test and the save happen off the page
  defp test_and_save(socket, form, secret) do
    network = socket.assigns.network
    name = socket.assigns.network_name
    message = TestMail.build(socket.assigns.recipient, {:network, name})

    input =
      socket
      |> base()
      |> Map.merge(Map.new(form, fn {key, value} -> {String.to_existing_atom(key), value} end))
      |> Map.put(:test, fn delivery -> test(network, delivery, message) end)

    hidden = fn -> secret end

    socket
    |> assign(sending: true)
    |> start_async(:save, fn -> save(input, hidden) end)
  end

  # nothing of what fails here may reach a crash report, which would carry the secret
  defp save(input, secret) do
    SaveNetworkMail.run(Map.put(input, :secret, secret.()))
  rescue
    _ -> {:error, :failed}
  end

  defp test(network, delivery, message) do
    case TestLimit.take(
           {:network_mail, network},
           System.monotonic_time(:second),
           @tests_per_hour
         ) do
      :ok -> NetworkMail.check_delivery(delivery, message)
      {:error, seconds} -> {:error, {:limited, div(seconds + 59, 60)}}
    end
  end

  @impl true
  def handle_async(:save, {:ok, :ok}, socket) do
    socket = socket |> assign(sending: false) |> load()

    {:noreply,
     assign(socket,
       form: form_of(socket.assigns.mail),
       version: socket.assigns.version + 1,
       info: gettext("The server accepted the test mail: saved. Look at your inbox.")
     )}
  end

  def handle_async(:save, {:ok, {:error, error}}, socket),
    do: {:noreply, assign(socket, sending: false, error: describe(error, socket.assigns.form))}

  def handle_async(:save, {:exit, _}, socket),
    do: {:noreply, assign(socket, sending: false, error: describe(:failed, socket.assigns.form))}

  @impl true
  def handle_info({:domain_event, _}, socket), do: {:noreply, load(socket)}
  def handle_info({:network_changed, _}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  # ------------------------------------------------------------------ texts

  defp describe({:invalid, _, :from}, _),
    do: gettext("The sender is not valid: address@domain or Name <address@domain>.")

  defp describe({:invalid, _, :host}, _),
    do: gettext("The server is not valid: only its name, with no scheme or port.")

  defp describe({:invalid, _, :port}, _), do: gettext("The port is not valid.")

  defp describe({:invalid, _, :username}, _),
    do: gettext("The user and the password go together: write both or neither.")

  defp describe({:invalid, _, :secret_required}, %{"provider" => "resend"}),
    do: gettext("Write the API key.")

  defp describe({:invalid, _, :secret_required}, _),
    do:
      gettext(
        "Write the password: it is asked again when the server, the port or the user changes."
      )

  defp describe({:invalid, _, _field}, _),
    do: gettext("That value is not among the ones that can be chosen.")

  defp describe({:test_failed, {:limited, minutes}}, _),
    do:
      ngettext(
        "Too many tests: at most 10 an hour in a network. Wait %{count} minute.",
        "Too many tests: at most 10 an hour in a network. Wait %{count} minutes.",
        minutes
      )

  defp describe({:test_failed, reason}, form),
    do:
      gettext("Nothing has been saved. %{reason}",
        reason: reason_text(reason, form["provider"])
      )

  defp describe({:forbidden, _}, _),
    do: gettext("You are not allowed to administer this network.")

  defp describe({:network_suspended, _}, _), do: gettext("The network is suspended: read only.")
  defp describe({:network_deleted, _}, _), do: gettext("The network no longer exists.")
  defp describe(_other, _), do: gettext("It could not be saved.")

  # the reasons of ML3 and of the limits of ML6, with no text of the server
  defp reason_text(:refused_port, _),
    do: gettext("Only the ports 465, 587 and 2525 can be used.")

  defp reason_text(:refused_address, _),
    do: gettext("That server is not on the public internet, so it cannot be used.")

  defp reason_text(:cannot_connect, _),
    do: gettext("Cannot connect. Check the server and the port.")

  defp reason_text(:encryption, _),
    do:
      gettext(
        "The connection could not be encrypted. Check the encryption, the port and that the certificate is valid for the name of the server."
      )

  defp reason_text(:credentials_refused, "resend"),
    do:
      gettext("The key was refused. Check it and that the sender's domain is verified in Resend.")

  defp reason_text(:credentials_refused, _), do: gettext("The user or the password was refused.")

  defp reason_text(:sender_or_recipient_refused, _),
    do: gettext("The sender or your address was refused.")

  defp reason_text(:timeout, _), do: gettext("The server did not answer in time.")

  defp reason_text(:unreadable, _),
    do: gettext("The stored password or key cannot be read any more: write it again.")

  defp reason_text(_other, _), do: gettext("It failed for another reason.")

  @reasons ~w(cannot_connect encryption credentials_refused sender_or_recipient_refused timeout other
              unreadable)a

  defp stored_reason(failure),
    do: Enum.find(@reasons, :other, &(Atom.to_string(&1) == failure))

  defp state(mail, instance) do
    cond do
      mail && !mail.unreadable? -> :own
      instance -> :instance
      true -> :none
    end
  end

  # ------------------------------------------------------------------ render

  @impl true
  def render(assigns) do
    assigns = assign(assigns, state: state(assigns.mail, assigns.instance))

    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/n/#{@network}/settings"}>{gettext("← Settings")}</.link>
      </p>
      <Cajetin.page_header
        title={gettext("E-mail")}
        intro={gettext("The mail that invitations, notices and PINs of this network go out with.")}
      />

      <section class="cj-card" aria-labelledby="state-title">
        <div class="cj-pad cj-stack">
          <h2 id="state-title" class="font-bold">{gettext("Now")}</h2>
          <p id="mail-state">
            <span class={[
              "cj-mark px-2 py-0.5 text-xs",
              if(@state == :none, do: "cj-warn", else: "cj-ok")
            ]}>
              {if @state == :none, do: "!", else: "✓"} {state_text(@state)}
            </span>
          </p>
          <p :if={@state == :none} class="cj-small">
            {gettext("Without mail, an invitation shows its link to be passed on by hand.")}
          </p>
          <p :if={!@instance} id="mail-recovery" class="cj-small">
            {gettext(
              "This installation has no mail of its own: people who belong to several networks will not be able to recover their password by e-mail."
            )}
          </p>
          <p :if={!@oauth} id="mail-oauth" class="cj-small">
            {gettext(
              "This server does not admit OAuth for this network: to connect Claude or ChatGPT it has to be listed in TEJENTE_OAUTH_NETWORKS on the server."
            )}
          </p>
          <div :if={@mail && @mail.failure} id="mail-failure">
            <Cajetin.notice kind={:error}>
              ! {failure_text(@mail)} {fallback_text(@instance)}
            </Cajetin.notice>
          </div>
        </div>
      </section>

      <Cajetin.notice :if={@info} id="mail-info" kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} id="mail-error" kind={:error}>! {@error}</Cajetin.notice>

      <.form
        for={%{}}
        as={:mail}
        id="mail-form"
        phx-change="change"
        phx-submit="save"
        autocomplete="off"
        style="display: flex; flex-direction: column; gap: 24px"
      >
        <section class="cj-card cj-pad" style="display: flex; flex-direction: column; gap: 16px">
          <h2 class="font-bold">{gettext("The mail of this network")}</h2>
          <div class="cj-field">
            <label for="mail_provider">{gettext("Provider")}</label>
            <select id="mail_provider" name="mail[provider]">
              <option value="smtp" selected={@form["provider"] == "smtp"}>SMTP</option>
              <option value="resend" selected={@form["provider"] == "resend"}>Resend</option>
            </select>
          </div>
          <Cajetin.field
            id="mail_from"
            name="mail[from]"
            label={gettext("Sender")}
            value={@form["from"]}
            placeholder="Estudio <red@example.com>"
            maxlength="320"
          />
          <%= if @form["provider"] == "smtp" do %>
            <Cajetin.field
              id="mail_host"
              name="mail[host]"
              label={gettext("Server")}
              value={@form["host"]}
              placeholder="smtp.example.com"
              maxlength="253"
            />
            <div class="cj-field">
              <label for="mail_port">{gettext("Port")}</label>
              <input
                type="text"
                inputmode="numeric"
                id="mail_port"
                name="mail[port]"
                value={@form["port"]}
                maxlength="5"
              />
              <span class="cj-label">{gettext("465, 587 or 2525.")}</span>
            </div>
            <div class="cj-field">
              <label for="mail_encryption">{gettext("Encryption")}</label>
              <select id="mail_encryption" name="mail[encryption]">
                <option value="starttls" selected={@form["encryption"] == "starttls"}>
                  STARTTLS
                </option>
                <option value="tls" selected={@form["encryption"] == "tls"}>
                  {gettext("TLS from the start")}
                </option>
              </select>
            </div>
            <Cajetin.field
              id="mail_username"
              name="mail[username]"
              label={gettext("User")}
              value={@form["username"]}
              maxlength="255"
              autocomplete="off"
            />
          <% end %>
          <div class="cj-field">
            <label for={"mail_secret_#{@version}"}>
              {if @form["provider"] == "resend", do: gettext("API key"), else: gettext("Password")}
            </label>
            <input
              type="password"
              id={"mail_secret_#{@version}"}
              name="mail[secret_value]"
              autocomplete="new-password"
              maxlength="1024"
              phx-update="ignore"
            />
            <span :if={@mail && @mail.secret? && !@mail.unreadable?} class="cj-label">
              {gettext("Stored. Leave it empty to keep it.")}
            </span>
          </div>
        </section>

        <p class="cj-small">
          {gettext("The test is sent to the address of your account, %{email}.", email: @recipient)}
          {gettext("Whoever runs the mail server can read what goes through it.")}
        </p>
        <div class="cj-actions">
          <Cajetin.button id="test-and-save" type="submit" disabled={@sending or @read_only}>
            {if @sending, do: gettext("Sending…"), else: gettext("Test and save")}
          </Cajetin.button>
          <Cajetin.button
            :if={@mail}
            id="stop-using"
            type="button"
            quiet
            phx-click="stop"
            disabled={@sending or @read_only}
          >
            {gettext("Stop using it")}
          </Cajetin.button>
          <span :if={@read_only} class="cj-label">
            {gettext("The network is suspended: read only.")}
          </span>
        </div>
      </.form>
    </Layouts.net>
    """
  end

  defp state_text(:own), do: gettext("This network uses its own mail")
  defp state_text(:instance), do: gettext("This network uses the mail of the instance")
  defp state_text(:none), do: gettext("This network has no mail")

  defp failure_text(mail) do
    reason = reason_text(stored_reason(mail.failure), mail.provider)

    if mail.failed_at,
      do:
        gettext("Its own mail failed on %{day}. %{reason}",
          day: Format.date(mail.failed_at),
          reason: reason
        ),
      else: reason
  end

  defp fallback_text(true), do: gettext("Messages go out by the mail of the instance.")

  defp fallback_text(false),
    do: gettext("There is no mail of the instance: nothing is being sent.")
end
