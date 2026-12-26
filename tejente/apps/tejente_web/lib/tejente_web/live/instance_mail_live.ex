defmodule TejenteWeb.InstanceMailLive do
  @moduledoc """
  The mail of the instance (ML4, ADR-116): what is configured, a test to the address of the account itself and
  the commands that change it on the server. Nothing here changes anything: who could point the mail elsewhere
  could read the recovery link of a network's admin (ADR-113). Of the key, the user and the password it says
  only that they are set, and it knows nothing of the mail of any network.
  """
  use TejenteWeb, :live_view

  alias Tejente.Shared.{Actor, Authorization}
  alias TejenteWeb.{Auth, Cajetin, Mail, Onboarding, Setup}
  alias TejenteWeb.Mail.{TestLimit, TestMail}

  @permission "ops.mail.read"

  @impl true
  def mount(_params, session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("E-mail"),
       mail: Mail.summary(),
       enabled: Mail.enabled?(),
       variables: Mail.variables(),
       recipient: Setup.email(socket.assigns.current_actor),
       actor: Auth.actor_reader(session),
       sending: false,
       result: nil
     )}
  end

  # whatever the event carries is ignored: the test goes to the address of the account and nowhere else
  @impl true
  def handle_event("test", _params, socket) do
    actor = socket.assigns.actor.()

    cond do
      not Authorization.allowed?(actor, @permission) ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("You are not allowed to access this page."))
         |> redirect(to: ~p"/")}

      socket.assigns.sending ->
        {:noreply, socket}

      not Mail.enabled?() ->
        {:noreply, assign(socket, result: :not_configured)}

      true ->
        {:noreply, send_test(socket, actor)}
    end
  end

  defp send_test(socket, actor) do
    case TestLimit.take(Actor.principal_id(actor)) do
      :ok ->
        # written here, in the language of the page
        message = TestMail.build(Setup.email(actor), :settings)

        socket
        |> assign(sending: true, result: nil)
        |> start_async(:test, fn -> Mail.check_delivery(message) end)

      {:error, seconds} ->
        assign(socket, result: {:limited, div(seconds + 59, 60)})
    end
  end

  @impl true
  def handle_async(:test, {:ok, answer}, socket),
    do: {:noreply, assign(socket, sending: false, result: answer)}

  def handle_async(:test, {:exit, _}, socket),
    do: {:noreply, assign(socket, sending: false, result: {:error, :other})}

  # ------------------------------------------------------------------ render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.instance flash={@flash} active={:email} {header_assigns(assigns)}>
      <div class="cj-page-head">
        <h1 class="cj-page-title">{gettext("E-mail")}</h1>
        <p class="cj-page-intro">
          {gettext("The mail of the instance. It is changed on the server, not here.")}
        </p>
      </div>

      <section class="cj-card" aria-labelledby="mail-title">
        <div class="cj-pad cj-stack">
          <h2 id="mail-title" class="font-bold">{gettext("Current configuration")}</h2>
          <p id="mail-state">
            <span class={["cj-mark px-2 py-0.5 text-xs", if(@enabled, do: "cj-ok", else: "cj-warn")]}>
              {if @enabled, do: "✓", else: "!"} {if @enabled,
                do: gettext("Configured"),
                else: gettext("Not configured")}
            </span>
          </p>
          <dl class="cj-mail-facts">
            <.fact id="mail-provider" label={gettext("Provider")} value={provider(@mail.provider)} />
            <.fact :if={@enabled} id="mail-from" label={gettext("Sender")} value={@mail.from} />
            <.fact
              :if={@mail.provider == :resend}
              id="mail-key"
              label={gettext("API key")}
              value={set(@mail.key?)}
            />
            <%= if @mail.provider == :smtp do %>
              <.fact id="mail-server" label={gettext("Server")} value={@mail.host} />
              <.fact id="mail-port" label={gettext("Port")} value={@mail.port} />
              <.fact id="mail-user" label={gettext("User")} value={set(@mail.username?)} />
              <.fact id="mail-password" label={gettext("Password")} value={set(@mail.password?)} />
            <% end %>
          </dl>
        </div>
      </section>

      <section class="cj-card" aria-labelledby="test-title">
        <div class="cj-pad cj-stack">
          <h2 id="test-title" class="font-bold">{gettext("Test")}</h2>
          <p :if={@enabled}>
            {gettext("It is sent to the address of your account, %{email}.", email: @recipient)}
          </p>
          <p :if={!@enabled} class="cj-muted">
            {gettext("There is no mail to test until it is configured on the server.")}
          </p>
          <div :if={@enabled} class="cj-actions">
            <Cajetin.button id="send-test" type="button" phx-click="test" disabled={@sending}>
              {if @sending, do: gettext("Sending…"), else: gettext("Send a test e-mail")}
            </Cajetin.button>
          </div>
          <div id="test-result" role="status">
            <Cajetin.notice :if={@result} kind={if @result == :ok, do: :ok, else: :error}>
              {if @result == :ok, do: "✓", else: "!"} {result_text(@result, @mail.provider)}
            </Cajetin.notice>
          </div>
        </div>
      </section>

      <section id="commands" class="cj-card" aria-labelledby="commands-title">
        <div class="cj-pad cj-stack">
          <h2 id="commands-title" class="font-bold">{gettext("Commands on the server")}</h2>
          <p class="cj-small">
            {gettext(
              "Run them on the server of Tejente. A password or a key is asked without showing it."
            )}
          </p>
          <p class="cj-small">{Onboarding.one_at_a_time()}</p>
          <Onboarding.other_ways />
          <div :for={group <- commands(@mail.provider, @variables)} class="cj-stack">
            <h3 class="font-bold">{group.title}</h3>
            <div :for={{line, index} <- Enum.with_index(group.lines)} class="cj-copy">
              <code id={"command-#{group.id}-#{index}"}>{line}</code>
              <Cajetin.button
                id={"copy-command-#{group.id}-#{index}"}
                type="button"
                aria-label={gettext("Copy: %{what}", what: line)}
                phx-click={JS.dispatch("tejente:copy", to: "#command-#{group.id}-#{index}")}
              >
                {gettext("Copy")}
              </Cajetin.button>
            </div>
          </div>
        </div>
      </section>

      <p id="network-mail-note" class="cj-menu-note">
        {gettext("Networks may send their own mail. What they have configured is not seen from here.")}
      </p>
    </Layouts.instance>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :any, required: true

  defp fact(assigns) do
    ~H"""
    <div>
      <dt class="cj-label">{@label}</dt>
      <dd id={@id}>{@value}</dd>
    </div>
    """
  end

  defp provider(:resend), do: "Resend"
  defp provider(:smtp), do: "SMTP"
  defp provider(:console), do: gettext("Server log (development)")
  defp provider(:none), do: gettext("None")
  defp provider(:other), do: gettext("Other")

  defp set(true), do: gettext("Set")
  defp set(false), do: gettext("Not set")

  defp result_text(:ok, _), do: gettext("It was accepted by the server; look at your inbox.")

  defp result_text(:not_configured, _), do: gettext("Mail is not configured.")

  defp result_text({:limited, minutes}, _),
    do:
      ngettext(
        "Too many tests: at most 5 an hour. Wait %{count} minute.",
        "Too many tests: at most 5 an hour. Wait %{count} minutes.",
        minutes
      )

  defp result_text({:error, :mail_unavailable}, _), do: gettext("Mail is not configured.")

  defp result_text({:error, :cannot_connect}, :resend),
    do: gettext("Cannot connect. Check that the server can reach api.resend.com.")

  defp result_text({:error, :cannot_connect}, _),
    do:
      gettext(
        "Cannot connect. Check TEJENTE_SMTP_HOST and TEJENTE_SMTP_PORT, and that the server lets this machine out."
      )

  defp result_text({:error, :encryption}, _),
    do:
      gettext(
        "The connection could not be encrypted. Check TEJENTE_SMTP_TLS, the port and that the certificate is valid for the name of the server."
      )

  defp result_text({:error, :credentials_refused}, :resend),
    do:
      gettext(
        "The key was refused. Check RESEND_API_KEY and that the domain of TEJENTE_MAIL_FROM is verified in Resend."
      )

  defp result_text({:error, :credentials_refused}, _),
    do:
      gettext(
        "The user or the password was refused. Check TEJENTE_SMTP_USERNAME and TEJENTE_SMTP_PASSWORD."
      )

  defp result_text({:error, :sender_or_recipient_refused}, _),
    do: gettext("The sender or your address was refused. Check TEJENTE_MAIL_FROM.")

  defp result_text({:error, :timeout}, :resend),
    do: gettext("Resend did not answer in time. Try again later.")

  defp result_text({:error, :timeout}, _),
    do:
      gettext("The server did not answer in time. Check TEJENTE_SMTP_HOST and TEJENTE_SMTP_PORT.")

  defp result_text({:error, :other}, _),
    do: gettext("It failed for another reason. Read the log of the server: sudo tejente logs app")

  # ------------------------------------------------------------------ commands

  @resend ~w(RESEND_API_KEY TEJENTE_MAIL_FROM TEJENTE_PUBLIC_URL)
  @smtp ~w(TEJENTE_SMTP_HOST TEJENTE_SMTP_PORT TEJENTE_SMTP_USERNAME TEJENTE_SMTP_PASSWORD TEJENTE_SMTP_TLS TEJENTE_MAIL_FROM TEJENTE_PUBLIC_URL)

  # `variables`: those of the provider in use and its sender, what removing it clears
  defp commands(:resend, variables) do
    [
      group("set", gettext("Change it"), set_lines(@resend)),
      group(
        "switch",
        gettext("Change provider, to SMTP"),
        clear_lines(["RESEND_API_KEY"]) ++ set_lines(@smtp -- ~w(TEJENTE_MAIL_FROM))
      ),
      group("remove", gettext("Remove it"), clear_lines(variables))
    ]
  end

  defp commands(:smtp, variables) do
    [
      group("set", gettext("Change it"), set_lines(@smtp)),
      group(
        "switch",
        gettext("Change provider, to Resend"),
        clear_lines(variables -- ["TEJENTE_MAIL_FROM"]) ++ set_lines(["RESEND_API_KEY"])
      ),
      group("remove", gettext("Remove it"), clear_lines(variables))
    ]
  end

  defp commands(_none, _variables) do
    [
      group("resend", gettext("Set it with Resend"), set_lines(@resend)),
      group("smtp", gettext("Set it with your own SMTP server"), set_lines(@smtp))
    ]
  end

  defp group(id, title, lines),
    do: %{id: id, title: title, lines: lines ++ ["sudo tejente restart"]}

  defp set_lines(variables), do: Enum.map(variables, &"sudo tejente config set #{&1}")
  defp clear_lines(variables), do: Enum.map(variables, &"sudo tejente config set #{&1} --clear")
end
