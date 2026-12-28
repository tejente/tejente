defmodule TejenteWeb.WelcomeLive do
  @moduledoc """
  Step 2 of the onboarding of a network (ON19–ON28), for an administrator of it while it has not ended:
  invite the first people and enter the network, or leave it for later; either ends the onboarding. The
  invitations are saved on the submission and their e-mails sent in a supervised task that closing or reloading the page does not stop. A link that could not be sent lives only
  in this page: in no address, flash or log (`Hidden`), and a reload does not bring it back.
  """
  use TejenteWeb, :live_view

  alias TejenteWeb.{Cajetin, NetworkWelcome, Onboarding}
  alias TejenteWeb.NetworkWelcome.Invite

  @impl true
  def mount(_params, _session, socket) do
    if NetworkWelcome.pending?(socket.assigns) do
      {:ok,
       assign(socket,
         page_title: gettext("Invite your team"),
         agent?: NetworkWelcome.agent?(socket.assigns),
         text: "",
         error: nil,
         refused: [],
         sent: [],
         queue: [],
         sender: nil
       )}
    else
      {:ok, push_navigate(socket, to: ~p"/n/#{socket.assigns.network}")}
    end
  end

  @impl true
  def handle_event("change", %{"emails" => text}, socket) when is_binary(text),
    do: {:noreply, assign(socket, text: kept(text))}

  # one at a time: nothing else is taken while the e-mails leave
  def handle_event(_event, _params, %{assigns: %{queue: [_ | _]}} = socket),
    do: {:noreply, socket}

  def handle_event("invite", %{"emails" => text}, socket) when is_binary(text) do
    socket = assign(socket, text: kept(text))

    case Invite.lines(text) do
      {:ok, emails} -> {:noreply, invite(socket, emails)}
      {:error, error} -> {:noreply, assign(socket, error: error, refused: [])}
    end
  end

  def handle_event("finish", _params, socket) do
    to = NetworkWelcome.finish(socket.assigns.current_actor, socket.assigns.network)
    {:noreply, push_navigate(socket, to: to)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # enough to say it is too long, and no more in memory
  defp kept(text), do: String.slice(text, 0, Invite.max_text() + 1)

  defp invite(socket, emails) do
    case Invite.create(socket.assigns.current_actor, socket.assigns.network, emails) do
      {:ok, created, refused} ->
        first = length(socket.assigns.sent)

        rows =
          for {one, index} <- Enum.with_index(created, first),
              do: %{id: index, email: one.email, mail: :sending, link: nil}

        socket
        |> assign(
          error: nil,
          refused: refused,
          text: Enum.map_join(refused, "\n", & &1.email),
          sent: socket.assigns.sent ++ rows,
          queue: Enum.zip(Enum.map(rows, & &1.id), created)
        )
        |> send_batch()

      # no longer an administrator
      {:error, _} ->
        push_navigate(socket, to: ~p"/n/#{socket.assigns.network}")
    end
  end

  defp send_batch(%{assigns: %{queue: []}} = socket), do: socket

  defp send_batch(socket) do
    %{queue: batch, network_name: name, locale: locale} = socket.assigns
    page = self()

    {:ok, pid} =
      Task.Supervisor.start_child(TejenteWeb.MailTasks, fn ->
        Invite.deliver_all(batch, page, name, locale)
      end)

    assign(socket, sender: Process.monitor(pid))
  end

  @impl true
  def handle_info({:invitation_sent, id, result}, socket),
    do: {:noreply, answered(socket, id, result)}

  # the sender died: what it did not answer for is shown to copy
  def handle_info({:DOWN, ref, :process, _, _}, %{assigns: %{sender: ref}} = socket) do
    socket =
      Enum.reduce(socket.assigns.queue, socket, fn {id, one}, socket ->
        answered(socket, id, Invite.failed(one.email, one.token))
      end)

    {:noreply, socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp answered(socket, id, result) do
    rows =
      Enum.map(socket.assigns.sent, fn
        %{id: ^id} = row ->
          %{row | mail: result.mail, link: if(result.mail != :sent, do: result.link)}

        row ->
          row
      end)

    assign(socket, sent: rows, queue: List.keydelete(socket.assigns.queue, id, 0))
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns, sending: assigns.queue != [], links: Enum.any?(assigns.sent, & &1.link))

    ~H"""
    <Onboarding.network_shell
      flash={@flash}
      network_name={@network_name}
      member_name={@member_name}
      step={2}
      agent?={@agent?}
      return_to={if @sent == [], do: ~p"/n/#{@network}/welcome/invite"}
    >
      <%= if @sent == [] do %>
        <div>
          <h1 class="cj-page-title">{gettext("You are in. Who else?")}</h1>
          <p class="cj-page-intro">
            {gettext(
              "Invite the first people. They will be able to read and contribute in the internal areas, and you can change their permissions whenever you want."
            )}
          </p>
          <p class="cj-page-intro">
            {gettext(
              "People will find it more useful once the network can answer something. You can also invite them later, from the members screen."
            )}
          </p>
        </div>
        <.invite_form
          text={@text}
          error={@error}
          refused={@refused}
          label={gettext("Invite")}
        >
          <Cajetin.button id="welcome-later" type="button" quiet phx-click="finish">
            {gettext("I will do it later")}
          </Cajetin.button>
        </.invite_form>
      <% else %>
        <div role="status">
          <h1 class="cj-page-title">{title(@sending, @links)}</h1>
          <p class="cj-page-intro">{intro(@sending, @sent)}</p>
        </div>
        <ul id="welcome-sent" class="cj-links" aria-label={gettext("Invitations")}>
          <li :for={row <- @sent} id={"invitation-#{row.id}"}>
            <div>
              <strong>{row.email}</strong>
              <code :if={row.link} id={"invitation-link-#{row.id}"}>{row.link.value}</code>
              <span :if={!row.link} class="cj-small cj-muted">{mail_word(row.mail)}</span>
            </div>
            <Cajetin.button
              :if={row.link}
              type="button"
              quiet
              aria-label={gettext("Copy link for %{email}", email: row.email)}
              phx-click={JS.dispatch("tejente:copy", to: "#invitation-link-#{row.id}")}
            >
              {gettext("Copy link")}
            </Cajetin.button>
          </li>
        </ul>
        <Cajetin.notice :if={@links} kind={:warn}>
          ! {gettext(
            "Copy them now: they will not be shown again. They work once and expire in 7 days."
          )}
        </Cajetin.notice>
        <.invite_form
          :if={@refused != [] or @error}
          text={@text}
          error={@error}
          refused={@refused}
          label={gettext("Invite")}
          disabled={@sending}
        />
        <div class="cj-actions">
          <Cajetin.button
            id="welcome-enter"
            type="button"
            phx-click="finish"
            disabled={@sending}
          >
            {gettext("Enter the network")}
          </Cajetin.button>
        </div>
      <% end %>
    </Onboarding.network_shell>
    """
  end

  attr :text, :string, required: true
  attr :error, :atom, required: true
  attr :refused, :list, required: true
  attr :label, :string, required: true
  attr :disabled, :boolean, default: false
  slot :inner_block

  defp invite_form(assigns) do
    assigns = assign(assigns, :wrong, assigns.refused != [] or assigns.error != nil)

    ~H"""
    <form id="welcome-invite" class="cj-onboarding-form" phx-change="change" phx-submit="invite">
      <div class="cj-field">
        <label for="welcome-emails">{gettext("E-mails, one per line")}</label>
        <textarea
          id="welcome-emails"
          name="emails"
          rows="5"
          maxlength={Invite.max_text()}
          autocomplete="off"
          autocapitalize="off"
          spellcheck="false"
          aria-invalid={@wrong && "true"}
          aria-describedby={if @wrong, do: "welcome-problems welcome-hint", else: "welcome-hint"}
        >{Phoenix.HTML.Form.normalize_value("textarea", @text)}</textarea>
        <p id="welcome-hint" class="cj-small cj-muted">
          {gettext("Up to %{count} at a time.", count: Invite.max_lines())}
        </p>
      </div>
      <div :if={@wrong} id="welcome-problems" class="cj-notice cj-error" role="alert">
        <p :if={@error}>! {problem(@error)}</p>
        <ul :if={@refused != []} id="welcome-refused" class="cj-refused">
          <li :for={line <- @refused}>! <strong>{line.email}</strong>: {reason(line.reason)}</li>
        </ul>
      </div>
      <div class="cj-actions">
        <Cajetin.button type="submit" disabled={@disabled} phx-disable-with={gettext("Inviting…")}>
          {@label}
        </Cajetin.button>
        {render_slot(@inner_block)}
      </div>
    </form>
    """
  end

  defp title(true, _), do: gettext("Sending the invitations")
  defp title(false, true), do: gettext("Send these links")
  defp title(false, false), do: gettext("Invitations sent")

  defp intro(true, _), do: gettext("This takes a few seconds.")

  defp intro(false, rows) do
    cond do
      Enum.any?(rows, &(&1.mail == :failed)) ->
        gettext("Some e-mails could not be sent. Pass those links yourself.")

      Enum.any?(rows, &(&1.mail == :unavailable)) ->
        gettext("Mail is not configured, so each person needs you to pass theirs.")

      true ->
        gettext("We have sent each person their link by e-mail.")
    end
  end

  defp mail_word(:sending), do: gettext("Sending…")
  defp mail_word(:sent), do: "✓ " <> gettext("Sent by e-mail")

  defp problem(:empty), do: gettext("Write at least one e-mail.")

  defp problem(:too_many),
    do:
      gettext("At most %{count} e-mails at a time. Nobody has been invited.",
        count: Invite.max_lines()
      )

  defp problem(:too_long), do: gettext("The text is too long. Nobody has been invited.")

  defp reason(:invalid), do: gettext("It is not a valid e-mail.")
  defp reason(:member), do: gettext("Already a member of the network.")
  defp reason(:invited), do: gettext("Already has a pending invitation.")
  defp reason({:other, sentence}), do: sentence
end
