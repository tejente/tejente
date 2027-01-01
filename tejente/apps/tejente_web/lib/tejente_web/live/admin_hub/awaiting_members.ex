defmodule TejenteWeb.AdminHub.AwaitingMembers do
  @moduledoc """
  NI18-NI20 (ADR-159): on the members screen of an imported network, those who wait to be invited: invite one
  or all, correct an e-mail or discard. Who would administer the network is said before anybody is invited.
  Every action is a use case of `networks` that reads again whether who asks still administers it.
  """
  use TejenteWeb, :live_component

  alias Tejente.Accounts.Users.Application.FindUserIdByEmail

  alias Tejente.Networks.Memberships.Application.{
    ChangeAwaitingEmail,
    DiscardAwaiting,
    InviteAwaiting,
    ListAwaiting
  }

  alias Tejente.Shared.Actor
  alias TejenteWeb.{Cajetin, Hidden, InvitationLink, MemberErrors, NetworkWelcome.Invite}

  @impl true
  def update(%{delivered: {actor_id, sent}}, socket),
    do: {:ok, assign(socket, links: Map.put(socket.assigns.links, actor_id, sent))}

  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if Map.has_key?(socket.assigns, :waiting),
        do: socket,
        else:
          assign(socket,
            waiting: [],
            notes: %{},
            links: %{},
            info: nil,
            error: nil,
            editing: nil,
            email_error: nil,
            email: nil
          )

    {:ok, load(socket)}
  end

  @impl true
  def handle_event("invite", %{"id" => actor_id}, socket) do
    socket = clear(socket)

    case invite(socket, actor_id) do
      {:ok, %{invitation: invitation, token: token} = made} ->
        sent = InvitationLink.deliver(invitation, token, socket.assigns.network_name)

        {:noreply,
         socket
         |> assign(
           links: Map.put(socket.assigns.links, actor_id, %{sent | link: Hidden.new(sent.link)}),
           notes: note_dropped(socket.assigns.notes, actor_id, made.dropped)
         )
         |> changed()}

      {:ok, :already_invited} ->
        {:noreply, socket |> assign(info: gettext("They were already invited.")) |> changed()}

      {:error, error} ->
        {:noreply, refused(socket, actor_id, error)}
    end
  end

  def handle_event("invite_all", _params, socket) do
    socket = clear(socket)
    pending = Enum.reject(socket.assigns.waiting, &(&1.invitation == :pending))

    case invite_all(socket, pending, [], %{}) do
      {:forbidden, socket} ->
        {:noreply, socket}

      {:done, made, notes, limit} ->
        send_all(socket, made)

        {:noreply,
         socket
         |> assign(
           notes: Map.merge(socket.assigns.notes, notes),
           info:
             ngettext("%{count} invitation made.", "%{count} invitations made.", length(made)),
           error: limit_text(limit)
         )
         |> changed()}
    end
  end

  def handle_event("edit", %{"id" => actor_id}, socket),
    do: {:noreply, socket |> clear() |> assign(editing: actor_id, email: nil)}

  def handle_event("cancel_edit", _params, socket),
    do: {:noreply, assign(socket, editing: nil, email_error: nil)}

  def handle_event("save_email", %{"email" => email}, socket) do
    input = Map.merge(base(socket), %{actor_id: socket.assigns.editing, email: email})

    case ChangeAwaitingEmail.run(input) do
      :ok ->
        {:noreply,
         socket
         |> clear()
         |> assign(
           info: gettext("E-mail changed."),
           notes: Map.delete(socket.assigns.notes, input.actor_id),
           links: Map.delete(socket.assigns.links, input.actor_id)
         )
         |> changed()}

      {:error, {:forbidden, _}} ->
        {:noreply, away(socket)}

      {:error, error} ->
        {:noreply, assign(socket, email: email, email_error: describe(error))}
    end
  end

  def handle_event("discard", %{"id" => actor_id}, socket) do
    case DiscardAwaiting.run(Map.put(base(socket), :actor_id, actor_id)) do
      :ok ->
        {:noreply,
         socket
         |> clear()
         |> assign(
           info: gettext("Discarded: they will not join."),
           links: Map.delete(socket.assigns.links, actor_id)
         )
         |> changed()}

      {:error, error} ->
        {:noreply, refused(socket, actor_id, error)}
    end
  end

  defp clear(socket),
    do: assign(socket, info: nil, error: nil, editing: nil, email_error: nil)

  defp base(socket), do: %{actor: socket.assigns.current_actor, network: socket.assigns.network}

  defp load(socket) do
    case ListAwaiting.run(base(socket)) do
      {:ok, waiting} -> assign(socket, waiting: waiting)
      {:error, _} -> assign(socket, waiting: [])
    end
  end

  # the list here, and the tables of the tab around it
  defp changed(socket) do
    send(self(), :awaiting_changed)
    load(socket)
  end

  defp invite(socket, actor_id) do
    user_id =
      with %{email: email} when is_binary(email) <-
             Enum.find(socket.assigns.waiting, &(&1.actor_id == actor_id)),
           {:ok, id} <- FindUserIdByEmail.run(%{actor: Actor.system(), email: email}) do
        id
      else
        _ -> nil
      end

    InviteAwaiting.run(Map.merge(base(socket), %{actor_id: actor_id, user_id: user_id}))
  end

  # one by one, so that what is made stays made: past the limit of a day nothing more is tried
  defp invite_all(_socket, [], made, notes), do: {:done, Enum.reverse(made), notes, nil}

  defp invite_all(socket, [member | rest], made, notes) do
    case invite(socket, member.actor_id) do
      {:ok, :already_invited} ->
        invite_all(socket, rest, made, notes)

      {:ok, one} ->
        notes = note_dropped(notes, member.actor_id, one.dropped)
        invite_all(socket, rest, [{member.actor_id, one} | made], notes)

      {:error, {:invitation_limit, limit}} ->
        {:done, Enum.reverse(made), notes, {limit, length(rest) + 1}}

      {:error, {:forbidden, _}} ->
        {:forbidden, away(socket)}

      {:error, error} ->
        invite_all(socket, rest, made, Map.put(notes, member.actor_id, describe(error)))
    end
  end

  # the mails go in a task: closing the page stops nothing, and what cannot be sent comes back to be copied
  defp send_all(_socket, []), do: :ok

  defp send_all(socket, made) do
    page = self()
    name = socket.assigns.network_name
    locale = Gettext.get_locale(TejenteWeb.Gettext)

    batch =
      for {actor_id, %{invitation: invitation, token: token}} <- made,
          do:
            {actor_id,
             %{email: invitation.email, invitation: invitation, token: Hidden.new(token)}}

    {:ok, _} =
      Task.Supervisor.start_child(TejenteWeb.MailTasks, fn ->
        Invite.deliver_all(batch, page, name, locale)
      end)

    :ok
  end

  defp limit_text(nil), do: nil

  defp limit_text({limit, left}),
    do:
      ngettext(
        "The limit of %{limit} invitations a day was reached: %{count} person still waits. Go on tomorrow.",
        "The limit of %{limit} invitations a day was reached: %{count} people still wait. Go on tomorrow.",
        left,
        limit: limit
      )

  defp refused(socket, _actor_id, {:forbidden, _}), do: away(socket)

  defp refused(socket, _actor_id, {:invitation_limit, _} = error),
    do: assign(socket, error: MemberErrors.describe(error, %{}))

  defp refused(socket, actor_id, error),
    do:
      socket
      |> assign(notes: Map.put(socket.assigns.notes, actor_id, describe(error)))
      |> changed()

  # who no longer administers the network is sent out of it
  defp away(socket), do: push_navigate(socket, to: "/n/#{socket.assigns.network}")

  defp describe(:account_not_eligible), do: gettext("This address cannot be invited.")
  defp describe(:no_email), do: gettext("There is no e-mail: write one first.")

  defp describe({:already_member, _}),
    do:
      gettext(
        "The account of that e-mail is already a member. Discard this one if it is the same person."
      )

  defp describe(error) when error in [:actor_taken, :actor_reserved],
    do:
      gettext(
        "Their name in the network is taken by somebody else. Discard them and invite them as a new person."
      )

  defp describe(:invalid_email), do: gettext("Write a valid e-mail.")
  defp describe(:email_taken), do: gettext("Another person who waits has that e-mail.")
  defp describe(error), do: MemberErrors.describe(error, %{})

  defp note_dropped(notes, _actor_id, []), do: notes

  defp note_dropped(notes, actor_id, dropped),
    do:
      Map.put(
        notes,
        actor_id,
        gettext("Not given, as the network no longer has them: %{roles}", roles: roles(dropped))
      )

  defp roles([]), do: "—"
  defp roles(roles), do: Enum.map_join(roles, ", ", &Layouts.role_label([&1]))

  defp admins(waiting),
    do: for(m <- waiting, m.admin, m.invitation != :pending, do: m.name)

  defp confirm_all(waiting) do
    case admins(waiting) do
      [] -> nil
      names -> gettext("Invite all? %{names} will administer the network.", names: listed(names))
    end
  end

  defp confirm_one(%{admin: true, name: name}),
    do: gettext("%{name} will administer the network. Invite them?", name: name)

  defp confirm_one(_member), do: nil

  defp listed(names), do: Enum.join(names, ", ")

  defp status(:none), do: gettext("not invited")
  defp status(:pending), do: gettext("invited")
  defp status(:expired), do: gettext("invitation expired")

  @impl true
  def render(assigns) do
    ~H"""
    <div id="awaiting" class="cj-stack">
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} id="awaiting-error" kind={:error}>! {@error}</Cajetin.notice>

      <section
        :if={@links != %{}}
        id="awaiting-links"
        class="cj-card cj-pad cj-stack"
        aria-live="polite"
      >
        <div :for={{actor_id, sent} <- @links} class="cj-field">
          <%= if sent.mail == :sent do %>
            <p>✓ {gettext("We have e-mailed the invitation to %{email}.", email: sent.email)}</p>
          <% else %>
            <label for={"awaiting-link-#{actor_id}"}>
              {gettext("Invitation link for %{email} (shown once)", email: sent.email)}
            </label>
            <input id={"awaiting-link-#{actor_id}"} readonly value={sent.link.value} />
            <div class="cj-actions">
              <Cajetin.button
                type="button"
                quiet
                aria-label={gettext("Copy link for %{email}", email: sent.email)}
                phx-click={JS.dispatch("tejente:copy", to: "#awaiting-link-#{actor_id}")}
              >
                {gettext("Copy link")}
              </Cajetin.button>
            </div>
          <% end %>
        </div>
      </section>

      <section :if={@waiting != []} class="cj-card cj-pad cj-stack" aria-labelledby="awaiting-title">
        <h2 id="awaiting-title" class="font-bold">{gettext("Waiting to join")}</h2>
        <p>
          {gettext(
            "They came with the imported network. They have no access until you invite them and they accept."
          )}
        </p>
        <Cajetin.notice :if={admins(@waiting) != []} id="awaiting-admins" kind={:warn}>
          ! {ngettext(
            "%{names} will administer the network if they accept. Invite them only if you want that.",
            "%{names} will administer the network if they accept. Invite them only if you want that.",
            length(admins(@waiting)),
            names: listed(admins(@waiting))
          )}
        </Cajetin.notice>
        <div
          :if={Enum.any?(@waiting, &(&1.invitation != :pending))}
          class="cj-actions"
        >
          <Cajetin.button
            id="invite-awaiting-all"
            type="button"
            phx-click="invite_all"
            phx-target={@myself}
            phx-disable-with={gettext("Inviting…")}
            data-confirm={confirm_all(@waiting)}
            disabled={@read_only}
          >{gettext("Invite all")}</Cajetin.button>
        </div>
        <div class="cj-table-wrap">
          <table class="cj-table">
            <thead>
              <tr>
                <th>{gettext("Member")}</th>
                <th>{gettext("Roles")}</th>
                <th>{gettext("Administration")}</th>
                <th>{gettext("Status")}</th>
                <th><span class="cj-sr">{gettext("Actions")}</span></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={m <- @waiting} data-awaiting={m.actor_id}>
                <td>
                  <strong>{m.name}</strong>
                  <span :if={m.name != m.actor_id} class="cj-label">({m.actor_id})</span>
                  <br /><span class="cj-label">{m.email || gettext("no e-mail")}</span>
                  <span :if={@notes[m.actor_id]} class="cj-small" role="status">
                    <br />! {@notes[m.actor_id]}
                  </span>
                </td>
                <td>
                  {roles(m.roles)}
                  <span :if={m.ended != []} class="cj-label">
                    <br />{gettext("Ended, not given back: %{roles}", roles: roles(m.ended))}
                  </span>
                  <span :if={m.gone != []} class="cj-label">
                    <br />{gettext("No longer in the network: %{roles}", roles: roles(m.gone))}
                  </span>
                </td>
                <td>{if m.admin, do: gettext("administers"), else: "—"}</td>
                <td>{status(m.invitation)}</td>
                <td>
                  <div class="cj-actions">
                    <button
                      :if={m.invitation != :pending}
                      id={"invite-#{m.actor_id}"}
                      type="button"
                      class="cj-btn cj-btn-quiet"
                      phx-click="invite"
                      phx-target={@myself}
                      phx-value-id={m.actor_id}
                      phx-disable-with={gettext("Inviting…")}
                      data-confirm={confirm_one(m)}
                      disabled={@read_only}
                      aria-label={gettext("Invite %{name}", name: m.name)}
                    >{gettext("Invite")}</button>
                    <button
                      id={"email-#{m.actor_id}"}
                      type="button"
                      class="cj-btn cj-btn-quiet"
                      phx-click="edit"
                      phx-target={@myself}
                      phx-value-id={m.actor_id}
                      disabled={@read_only}
                      aria-label={gettext("Change the e-mail of %{name}", name: m.name)}
                    >{gettext("Change e-mail")}</button>
                    <button
                      id={"discard-#{m.actor_id}"}
                      type="button"
                      class="cj-btn cj-btn-quiet"
                      phx-click="discard"
                      phx-target={@myself}
                      phx-value-id={m.actor_id}
                      disabled={@read_only}
                      data-confirm={
                        gettext("Discard %{name}? They will not be able to join with that name.",
                          name: m.name
                        )
                      }
                      aria-label={gettext("Discard %{name}", name: m.name)}
                    >{gettext("Discard")}</button>
                  </div>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <form
          :if={@editing}
          id="awaiting-email"
          phx-submit="save_email"
          phx-target={@myself}
          class="cj-stack"
          novalidate
        >
          <Cajetin.field
            id="awaiting_email"
            name="email"
            type="email"
            label={gettext("New e-mail of %{name}", name: name_of(@waiting, @editing))}
            value={@email}
            error={@email_error}
            autocomplete="off"
            phx-mounted={JS.focus()}
          />
          <p class="cj-small">
            {gettext("An invitation sent to the old address stops working.")}
          </p>
          <div class="cj-actions">
            <Cajetin.button type="submit">{gettext("Save")}</Cajetin.button>
            <Cajetin.button type="button" quiet phx-click="cancel_edit" phx-target={@myself}>
              {gettext("Cancel")}
            </Cajetin.button>
          </div>
        </form>
      </section>
    </div>
    """
  end

  defp name_of(waiting, actor_id),
    do: Enum.find_value(waiting, actor_id, &(&1.actor_id == actor_id && &1.name))
end
