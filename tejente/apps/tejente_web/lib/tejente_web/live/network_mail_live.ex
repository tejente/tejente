defmodule TejenteWeb.NetworkMailLive do
  @moduledoc """
  The mail of a network (ML6, ADR-118), for its administrators: whether it uses its own, the one of the instance
  or none, why its own last failed, and the form. «Test and save» sends a mail to the address of the
  administrator and saves only if the server accepts it. The secret is never shown: the field is always empty,
  and it is not kept in the state of the page. Each use case checks the admin flag again.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Settings.Application.{GetNetworkMail, RemoveNetworkMail}
  alias TejenteWeb.{Cajetin, Format, Mail, NetworkMailForm, Setup}
  alias TejenteWeb.OAuth.Pilot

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

    {:ok, assign(socket, form: NetworkMailForm.of(socket.assigns.mail))}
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

  @impl true
  def handle_event("change", %{"mail" => params}, socket),
    do: {:noreply, assign(socket, form: NetworkMailForm.written(socket.assigns.form, params))}

  def handle_event("save", _params, %{assigns: %{sending: true}} = socket), do: {:noreply, socket}

  def handle_event("save", %{"mail" => params}, socket) do
    form = NetworkMailForm.written(socket.assigns.form, params)
    socket = assign(socket, form: form, info: nil, error: nil)
    to = Map.take(socket.assigns, [:network_name, :recipient])

    # the test and the save happen off the page
    case NetworkMailForm.saving(Map.merge(base(socket), to), form, params["secret_value"]) do
      {:ok, save} -> {:noreply, socket |> assign(sending: true) |> start_async(:save, save)}
      {:error, message} -> {:noreply, assign(socket, error: message)}
    end
  end

  def handle_event("stop", _params, socket) do
    case RemoveNetworkMail.run(base(socket)) do
      :ok ->
        socket = socket |> load() |> assign(info: gettext("Removed."), error: nil)

        {:noreply,
         assign(socket, form: NetworkMailForm.blank(), version: socket.assigns.version + 1)}

      {:error, error} ->
        {:noreply,
         assign(socket, error: NetworkMailForm.describe(error, socket.assigns.form), info: nil)}
    end
  end

  @impl true
  def handle_async(:save, {:ok, :ok}, socket) do
    socket = socket |> assign(sending: false) |> load()

    {:noreply,
     assign(socket,
       form: NetworkMailForm.of(socket.assigns.mail),
       version: socket.assigns.version + 1,
       info: gettext("The server accepted the test mail: saved. Look at your inbox.")
     )}
  end

  def handle_async(:save, {:ok, {:error, error}}, socket),
    do:
      {:noreply,
       assign(socket, sending: false, error: NetworkMailForm.describe(error, socket.assigns.form))}

  def handle_async(:save, {:exit, _}, socket),
    do:
      {:noreply,
       assign(socket,
         sending: false,
         error: NetworkMailForm.describe(:failed, socket.assigns.form)
       )}

  @impl true
  def handle_info({:domain_event, _}, socket), do: {:noreply, load(socket)}
  def handle_info({:network_changed, _}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  # ------------------------------------------------------------------ texts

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
          <NetworkMailForm.fields form={@form} version={@version} stored={@mail} />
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
    reason = NetworkMailForm.reason(stored_reason(mail.failure), mail.provider)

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
