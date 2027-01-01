defmodule TejenteWeb.SettingsLive do
  @moduledoc """
  The account, under the avatar (UX1): who is signed in, their networks and keys, how to leave, and
  the administration screens they are allowed to use. `?net=<id>` is the network they came from; it
  counts only if they belong to it. Ajustes (F1): the e-mail and the name in the network, read-only; the
  password (AUTH13) and the open sessions (AUTH16).
  """
  use TejenteWeb, :live_view

  alias Tejente.Accounts.LegalTexts.Application.LastAcceptance

  alias Tejente.Accounts.Users.Application.{
    ChangeLocale,
    ChangePassword,
    FindEmails,
    ListSessions,
    RevokeOtherSessions,
    RevokeSession
  }

  alias Tejente.Networks.Memberships.Application.{ListDirectory, ResolveMember}
  alias Tejente.Shared.{Actor, Authorization}
  alias TejenteWeb.{Cajetin, Format, InstanceScope, LegalAcceptance, Locale, UserAgentLabel}
  alias TejenteWeb.Mail.AccountMail

  defp instance_links do
    [
      {"networks.network.list", "/admin/networks", gettext("Manage networks")},
      {"knowledge.ai_cost.read", "/admin/ai-costs", gettext("AI costs of the instance")},
      {"ops.outbox.manage", "/outbox", "Outbox"}
    ]
  end

  # WB20: a platform account goes back to its menu from here, whatever it holds
  defp instance(actor) do
    menu = if InstanceScope.menu?(actor), do: [{"/admin", gettext("Instance menu")}], else: []

    menu ++
      for(
        {permission, path, label} <- instance_links(),
        Authorization.allowed?(actor, permission),
        do: {path, label}
      )
  end

  @impl true
  def mount(params, session, socket) do
    actor = socket.assigns.current_actor
    user_id = Actor.principal_id(actor)
    email = email(user_id)
    member = member(user_id, params["net"])

    {:ok,
     socket
     |> assign(
       page_title: gettext("Settings"),
       email: email,
       member: member,
       network_name: network_name(actor, member, user_id),
       session_token: session["user_token"],
       password_info: nil,
       password_error: nil,
       locale_options: Locale.options(),
       instance: instance(actor),
       legal_pending: LegalAcceptance.pending(actor),
       accepted: last_acceptance(actor)
     )
     |> load_sessions()}
  end

  defp last_acceptance(actor) do
    {:ok, acceptance} = LastAcceptance.run(%{actor: actor})
    acceptance
  end

  defp accepted_text(%{number: nil, accepted_at: at}),
    do:
      gettext(
        "You accepted the default text of the terms of use and the privacy policy on %{date}.",
        date: Format.date(at)
      )

  defp accepted_text(%{number: number, accepted_at: at}),
    do:
      gettext(
        "You accepted publication %{number} of the terms of use and the privacy policy on %{date}.",
        number: number,
        date: Format.date(at)
      )

  # The address of the signed-in account only, read by the composition root (MB7).
  defp email(user_id) do
    case FindEmails.run(%{actor: Actor.system(), user_ids: [user_id]}) do
      {:ok, emails} -> Map.get(emails, user_id)
      _ -> nil
    end
  end

  defp settings_path(nil), do: ~p"/settings"
  defp settings_path(member), do: ~p"/settings?#{[net: member.network]}"

  defp member(_user_id, nil), do: nil

  defp member(user_id, network) do
    case ResolveMember.run(%{user_id: user_id, network: network}) do
      {:ok, member} -> member
      _ -> nil
    end
  end

  # The name the admin gave this person in the network: theirs to see, not to change.
  defp network_name(_actor, nil, _user_id), do: nil

  defp network_name(actor, member, _user_id) do
    case ListDirectory.run(%{actor: actor, network: member.network}) do
      {:ok, %{members: members}} ->
        Enum.find_value(members, member.actor.id, &(&1.actor_id == member.actor.id && &1.name))

      _ ->
        member.actor.id
    end
  end

  defp load_sessions(socket) do
    {:ok, sessions} =
      ListSessions.run(%{
        actor: socket.assigns.current_actor,
        session_token: socket.assigns.session_token
      })

    assign(socket, sessions: sessions, now: DateTime.utc_now())
  end

  # ---------------------------------------------------------------- password (AUTH13)

  @impl true
  def handle_event("change_password", %{"pw" => pw}, socket) do
    socket = assign(socket, password_info: nil, password_error: nil)

    if pw["new"] != pw["repeat"] do
      {:noreply, assign(socket, password_error: gettext("The passwords do not match."))}
    else
      change(socket, pw)
    end
  end

  # I18N2: the language is the person's own. The page is opened again in it (a redirect, not a patch):
  # the texts that do not depend on an assign and the `lang` of the root layout only change on a new render.
  def handle_event("change_locale", %{"locale" => value}, socket) do
    with code when is_binary(code) <- Locale.supported_code(value),
         :ok <- ChangeLocale.run(%{actor: socket.assigns.current_actor, locale: code}) do
      Locale.put(code)

      {:noreply,
       socket
       |> put_flash(:info, gettext("Language saved."))
       |> redirect(to: settings_path(socket.assigns.member))}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("revoke_session", %{"id" => id}, socket) do
    _ = RevokeSession.run(%{actor: socket.assigns.current_actor, id: id})
    {:noreply, load_sessions(socket)}
  end

  def handle_event("revoke_others", _params, socket) do
    :ok =
      RevokeOtherSessions.run(%{
        actor: socket.assigns.current_actor,
        session_token: socket.assigns.session_token
      })

    {:noreply, load_sessions(socket)}
  end

  defp change(socket, pw) do
    result =
      ChangePassword.run(%{
        actor: socket.assigns.current_actor,
        current_password: pw["current"],
        new_password: pw["new"],
        session_token: socket.assigns.session_token,
        close_others: pw["close_others"] != "false"
      })

    case result do
      :ok ->
        sent? = notify(socket.assigns.email)

        info =
          gettext("Password changed.") <>
            if(sent?, do: " " <> gettext("We have sent you a notice by e-mail."), else: "")

        {:noreply, socket |> assign(password_info: info) |> load_sessions()}

      {:error, :invalid_credentials} ->
        {:noreply,
         assign(socket, password_error: gettext("The current password is not correct."))}

      {:error, {:invalid, _module, _reason}} ->
        {:noreply,
         assign(socket,
           password_error: gettext("The password must have between 12 and 72 characters.")
         )}

      {:error, _other} ->
        {:noreply, assign(socket, password_error: gettext("The password could not be changed."))}
    end
  end

  # Only when there is mail for the account (ML8): a notice, never the password.
  defp notify(email) when is_binary(email) do
    AccountMail.deliver(%{
      to: email,
      subject: dgettext("mail", "You have changed your password"),
      text:
        dgettext(
          "mail",
          "Your Tejente password has been changed. If it was not you, ask whoever administers your network to reset it."
        ),
      html:
        "<p>#{dgettext("mail", "Your Tejente password has been changed.")}</p><p>#{dgettext("mail", "If it was not you, ask whoever administers your network to reset it.")}</p>"
    }) == :ok
  end

  defp notify(_email), do: false

  defp ago(at, now) do
    minutes = max(div(DateTime.diff(now, at), 60), 0)

    cond do
      minutes < 1 -> gettext("Now")
      minutes < 60 -> gettext("%{count} min ago", count: minutes)
      minutes < 1440 -> gettext("%{count} h ago", count: div(minutes, 60))
      true -> gettext("%{count} d ago", count: div(minutes, 1440))
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.access
      flash={@flash}
      current_actor={@current_actor}
      legal_pending={@legal_pending}
      return_to={settings_path(@member)}
    >
      <div id="settings" class="cj-stack">
        <Cajetin.page_header
          title={gettext("Settings")}
          intro={gettext("Your account works for all your networks.")}
        />
        <section id="profile" class="cj-card">
          <div class="cj-pad cj-stack">
            <div>
              <div class="cj-label">{gettext("E-mail")}</div>
              <strong>{@email}</strong>
              <p class="cj-small">
                {gettext(
                  "You use it to sign in and to connect your agents. If it has to change, whoever administers the instance changes it."
                )}
              </p>
            </div>
            <div :if={@network_name}>
              <div class="cj-label">{gettext("What you are called in the network")}</div>
              <strong>{@network_name}</strong>
              <p class="cj-small">{gettext("Whoever administers the network sets it.")}</p>
            </div>
          </div>
          <div class="cj-strip">
            <div class="cj-cell cj-actions">
              <.link navigate={~p"/networks?todas=1"}>{gettext("My networks")}</.link>
              <.link :if={@member} navigate={~p"/n/#{@member.network}/connect"}>
                {gettext("Keys of your agents")}
              </.link>
              <.link href={~p"/log-out"} method="delete">{gettext("Sign out")}</.link>
            </div>
          </div>
        </section>
        <section :if={@accepted} class="cj-card" id="legal-acceptance">
          <div class="cj-pad cj-stack">
            <h2 class="font-bold">{gettext("Terms and privacy")}</h2>
            <p id="legal-accepted">{accepted_text(@accepted)}</p>
          </div>
          <div class="cj-strip">
            <div class="cj-cell cj-actions">
              <.link href={~p"/legal/terms"}>{gettext("Terms of use")}</.link>
              <.link href={~p"/legal/privacy"}>{gettext("Privacy policy")}</.link>
            </div>
          </div>
        </section>
        <section class="cj-card" id="language">
          <div class="cj-pad cj-stack">
            <h2 class="font-bold">{gettext("Language")}</h2>
            <form id="locale-form" phx-change="change_locale" class="cj-field">
              <label for="locale-select">{gettext("Language of the application")}</label>
              <select id="locale-select" name="locale">
                <option
                  :for={{code, name} <- @locale_options}
                  value={code}
                  selected={code == @locale}
                  lang={code}
                >
                  {name}
                </option>
              </select>
            </form>
          </div>
        </section>
        <section class="cj-card" id="password">
          <div class="cj-pad cj-stack">
            <h2 class="font-bold">{gettext("Password")}</h2>
            <div :if={@password_info} id="password-info">
              <Cajetin.notice kind={:ok}>✓ {@password_info}</Cajetin.notice>
            </div>
            <div :if={@password_error} id="password-error">
              <Cajetin.notice kind={:error}>! {@password_error}</Cajetin.notice>
            </div>
            <form id="password-form" method="post" phx-submit="change_password" class="cj-stack">
              <Cajetin.field
                id="pw-current"
                name="pw[current]"
                type="password"
                label={gettext("Current password")}
                autocomplete="current-password"
                required
              />
              <Cajetin.field
                id="pw-new"
                name="pw[new]"
                type="password"
                label={gettext("New password")}
                autocomplete="new-password"
                minlength="12"
                maxlength="72"
                required
              />
              <p class="cj-small">
                {gettext("Between 12 and 72 characters. A phrase is better than a word.")}
              </p>
              <Cajetin.field
                id="pw-repeat"
                name="pw[repeat]"
                type="password"
                label={gettext("Repeat the new one")}
                autocomplete="new-password"
                minlength="12"
                maxlength="72"
                required
              />
              <label class="cj-choice">
                <input type="hidden" name="pw[close_others]" value="false" />
                <input
                  id="pw-close-others"
                  type="checkbox"
                  name="pw[close_others]"
                  value="true"
                  checked
                /> {gettext("Close my other sessions when I change it")}
              </label>
              <div class="cj-row">
                <Cajetin.button type="submit">{gettext("Change password")}</Cajetin.button>
                <span class="cj-small">{gettext("Your connected agents keep working.")}</span>
              </div>
            </form>
          </div>
        </section>
        <section class="cj-card" id="sessions">
          <div class="cj-pad cj-stack">
            <h2 class="font-bold">{gettext("Open sessions")}</h2>
            <div
              :for={s <- @sessions}
              class="cj-session-row"
              data-session={s.id}
              data-current={s.current && "true"}
            >
              <strong>{UserAgentLabel.label(s.user_agent)}</strong>
              <span class="cj-label">{if s.current,
                do: gettext("This session"),
                else: ago(s.inserted_at, @now)}</span>
              <button
                :if={!s.current}
                id={"revoke-#{s.id}"}
                type="button"
                class="cj-btn cj-btn-quiet"
                phx-click="revoke_session"
                phx-value-id={s.id}
              >
                {gettext("Close")}
              </button>
            </div>
            <div class="cj-row">
              <button
                :if={Enum.any?(@sessions, &(!&1.current))}
                id="revoke-others"
                type="button"
                class="cj-btn cj-btn-quiet"
                phx-click="revoke_others"
              >
                {gettext("Close all the others")}
              </button>
              <.link :if={@member} navigate={~p"/n/#{@member.network}/connect"} class="font-bold">
                {gettext("Your connected agents →")}
              </.link>
            </div>
          </div>
        </section>
        <section :if={@member && @member.admin} id="network-admin" class="cj-card">
          <div class="cj-pad cj-actions">
            <strong>{gettext("Administer the network")}</strong>
            <.link navigate={~p"/n/#{@member.network}/admin"}>{gettext("Areas and members")}</.link>
            <.link navigate={~p"/n/#{@member.network}/admin?#{[tab: "roles"]}"}>{gettext("Roles")}</.link>
            <.link navigate={~p"/n/#{@member.network}/settings/network"}>{gettext("Network settings")}</.link>
            <.link navigate={~p"/n/#{@member.network}/admin?#{[tab: "costs"]}"}>{gettext("Costs")}</.link>
          </div>
        </section>
        <section :if={@instance != []} id="instance-admin" class="cj-card">
          <div class="cj-pad cj-actions">
            <strong>{gettext("Administer the installation")}</strong>
            <.link :for={{path, label} <- @instance} navigate={path}>{label}</.link>
          </div>
        </section>
        <Layouts.build_info />
      </div>
    </Layouts.access>
    """
  end
end
