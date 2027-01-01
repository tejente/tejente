defmodule TejenteWeb.AdminHub.MembersTab do
  @moduledoc """
  The Miembros tab of the admin hub (MB2, IV1, IV4, ML2, MB7, AH1, AH3): who is in the network, invite by e-mail
  link, the open invitations, the door for creating an account with a password, and the privacy and notices
  form. A member is edited on its own page (`MemberLive`). Every action is a use case of `networks` that
  checks the admin itself.
  """
  use TejenteWeb, :live_component

  alias TejenteWeb.{
    Cajetin,
    Directory,
    Format,
    InvitationLink,
    MemberErrors,
    RolesAdmin
  }

  alias Tejente.Networks.Memberships.Application.{
    CreateInvitation,
    ListDirectory,
    ListInvitations,
    ListMembers,
    ResendInvitation,
    RevokeInvitation
  }

  alias Tejente.Networks.Roles.Application.ListRoles
  alias Tejente.Networks.Settings.Application.SharingSettings

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if Map.has_key?(socket.assigns, :members),
        do: socket,
        else: assign(socket, info: nil, error: nil, created: nil, inviting: false)

    {:ok, load(socket)}
  end

  defp load(socket) do
    input = base(socket)
    {:ok, members} = ListMembers.run(input)
    {:ok, invitations} = ListInvitations.run(input)
    {:ok, roles} = ListRoles.run(%{input | actor: RolesAdmin.acting(input.actor)})
    {:ok, directory} = ListDirectory.run(input)
    {:ok, sharing} = SharingSettings.run(input)
    # an admin sees the e-mails here whether or not the network shows them to the others
    by_user = Directory.emails(directory.members)

    assign(socket,
      members: members,
      emails: Map.new(directory.members, &{&1.actor_id, by_user[&1.user_id]}),
      sharing: sharing,
      invitations: invitations,
      role_options: for(r <- roles, r.state == :active, do: r.id)
    )
  end

  defp base(socket), do: %{actor: socket.assigns.current_actor, network: socket.assigns.network}

  @impl true
  def handle_event("show_invite", _params, socket),
    do: {:noreply, assign(socket, inviting: true, created: nil, error: nil, info: nil)}

  def handle_event("cancel", _params, socket),
    do: {:noreply, assign(socket, inviting: false, error: nil)}

  def handle_event("invite", %{"invite" => f}, socket) do
    cmd = %{
      email: f["email"],
      actor_id: String.trim(f["actor_id"] || ""),
      kind: kind(f["kind"]),
      roles: roles(f["roles"]),
      admin: f["admin"] == "true"
    }

    case CreateInvitation.run(Map.merge(base(socket), cmd)) do
      {:ok, %{invitation: invitation, token: token}} ->
        {:noreply, issued(socket, invitation, token)}

      {:error, error} ->
        {:noreply,
         assign(socket, error: MemberErrors.describe(error, cmd), info: nil, created: nil)}
    end
  end

  def handle_event("resend", %{"id" => id}, socket) do
    case ResendInvitation.run(Map.put(base(socket), :id, id)) do
      {:ok, %{invitation: invitation, token: token}} ->
        {:noreply, issued(socket, invitation, token)}

      {:error, error} ->
        {:noreply, assign(socket, error: MemberErrors.describe(error, %{}), info: nil)}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    case RevokeInvitation.run(Map.put(base(socket), :id, id)) do
      :ok ->
        {:noreply,
         socket
         |> load()
         |> assign(info: gettext("Invitation revoked."), error: nil, created: nil)}

      {:error, error} ->
        {:noreply, assign(socket, error: MemberErrors.describe(error, %{}), info: nil)}
    end
  end

  def handle_event("sharing", %{"sharing" => f}, socket) do
    flags = %{
      show_member_emails: f["show_member_emails"] == "true",
      email_document_notices: f["email_document_notices"] == "true"
    }

    case SharingSettings.run(Map.merge(base(socket), flags)) do
      {:ok, _} ->
        {:noreply, socket |> load() |> assign(info: gettext("Changes saved."), error: nil)}

      {:error, error} ->
        {:noreply, assign(socket, error: MemberErrors.describe(error, %{}), info: nil)}
    end
  end

  # The e-mail goes out after the invitation is saved (ML2); the link is also shown once.
  defp issued(socket, invitation, token) do
    socket
    |> load()
    |> assign(
      created: InvitationLink.deliver(invitation, token, socket.assigns.network_name),
      inviting: false,
      error: nil,
      info: nil
    )
  end

  defp kind("agent"), do: :agent
  defp kind(_), do: :person

  defp roles(text),
    do:
      (text || "")
      |> String.split(",", trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

  defp roles_text([]), do: "—"
  defp roles_text(roles), do: Enum.map_join(roles, ", ", &Layouts.role_label([&1]))

  defp state_mark(:pending), do: {:proposed, gettext("pending")}
  defp state_mark(:expired), do: {:expired, gettext("expired")}
  defp state_mark(:accepted), do: {:active, gettext("accepted")}
  defp state_mark(:revoked), do: {:archived, gettext("revoked")}

  defp sharing_options,
    do: [
      show_member_emails: gettext("Members see each other's e-mails"),
      email_document_notices: gettext("E-mail notices of shared documents")
    ]

  @impl true
  def render(assigns) do
    ~H"""
    <div id="members">
      <Cajetin.notice kind={:warn}>
        ○ {gettext(
          "Administering does not give access to claims: each member reads according to their roles."
        )}
      </Cajetin.notice>
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <section
        :if={@created}
        id="created"
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 12px"
      >
        <h2 class="font-bold">{gettext("Invitation for %{email}", email: @created.email)}</h2>
        <Cajetin.notice :if={@created.mail == :sent} kind={:ok}>
          ✓ {gettext("We have e-mailed the link. If it does not arrive, you can copy it here.")}
        </Cajetin.notice>
        <Cajetin.notice :if={@created.mail == :failed} kind={:error}>
          ! {gettext("The e-mail could not be sent. Copy the link and send it yourself.")}
        </Cajetin.notice>
        <Cajetin.notice :if={@created.mail == :unavailable} kind={:warn}>
          ○ {gettext("This installation does not send e-mails: copy the link and send it yourself.")}
        </Cajetin.notice>
        <Cajetin.notice kind={:warn}>
          ! {gettext("Copy it now: it will not be shown again. It works only once.")}
        </Cajetin.notice>
        <div class="cj-field">
          <label for="invite_link">{gettext("Invitation link")}</label>
          <input id="invite_link" readonly value={@created.link} />
        </div>
      </section>

      <.live_component
        module={TejenteWeb.AdminHub.AwaitingMembers}
        id="awaiting-members"
        network={@network}
        network_name={@network_name}
        current_actor={@current_actor}
        read_only={@read_only}
      />

      <div class="cj-table-wrap">
        <table class="cj-table">
          <thead>
            <tr>
              <th>{gettext("Member")}</th>
              <th>{gettext("Type")}</th>
              <th>{gettext("Roles")}</th>
              <th>{gettext("Administration")}</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={m <- @members} data-member={m.actor_id}>
              <td>
                <.link
                  id={"member-#{m.actor_id}"}
                  navigate={"/n/#{@network}/admin/members/#{m.actor_id}"}
                >
                  <strong>{m.name}</strong>
                </.link>
                <span :if={m.name != m.actor_id} class="cj-label">({m.actor_id})</span>
                <br /><span class="cj-label">{@emails[m.actor_id]}</span>
              </td>
              <td>{if m.kind == :agent, do: gettext("Agent"), else: gettext("Person")}</td>
              <td>{roles_text(m.roles)}</td>
              <td>
                <Cajetin.state_mark :if={m.admin} state={:active} />
                <span :if={m.admin}>{gettext("administers")}</span>
                <span :if={!m.admin}>—</span>
              </td>
              <td style="white-space: nowrap">
                <.link
                  navigate={"/n/#{@network}/admin/members/#{m.actor_id}"}
                  class="cj-btn cj-btn-quiet"
                  id={"edit-#{m.actor_id}"}
                >{gettext("Edit")}</.link>
                <.link
                  :if={m.kind == :person && m.actor_id != @member.id}
                  id={"reset-#{m.actor_id}"}
                  navigate={"/n/#{@network}/members/#{m.actor_id}/reset"}
                  class="cj-btn cj-btn-quiet"
                >{gettext("Reset password")}</.link>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <.form
        for={%{}}
        as={:sharing}
        id="sharing-form"
        phx-submit="sharing"
        phx-target={@myself}
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 12px"
      >
        <h2 class="font-bold">{gettext("Privacy and notices")}</h2>
        <label :for={{key, label} <- sharing_options()}>
          <input type="hidden" name={"sharing[#{key}]"} value="false" />
          <input
            type="checkbox"
            name={"sharing[#{key}]"}
            value="true"
            checked={@sharing[key]}
            style="width: auto; min-height: 0"
          /> {label}
        </label>
        <div>
          <Cajetin.button type="submit" disabled={@read_only}>{gettext("Save")}</Cajetin.button>
        </div>
      </.form>

      <div :if={!@inviting}>
        <div class="cj-actions">
          <Cajetin.button
            id="show-invite"
            phx-click="show_invite"
            phx-target={@myself}
            disabled={@read_only}
          >{gettext("Invite a person")}</Cajetin.button>
          <Cajetin.button id="new-account" quiet navigate={"/n/#{@network}/members/new-account"}>
            {gettext("Sign up with a password")}
          </Cajetin.button>
        </div>
      </div>

      <.form
        :if={@inviting}
        for={%{}}
        as={:invite}
        id="invite-form"
        phx-submit="invite"
        phx-target={@myself}
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 16px"
      >
        <h2 class="font-bold">{gettext("Invite a person")}</h2>
        <Cajetin.notice kind={:warn}>
          ○ {gettext(
            "We send a single-use link to that e-mail; it expires in 7 days. Only the link lets them join: having an account with that e-mail is not enough."
          )}
        </Cajetin.notice>
        <Cajetin.field
          id="invite_email"
          name="invite[email]"
          label={gettext("E-mail of the person")}
          type="email"
        />
        <div class="cj-field">
          <Cajetin.field
            id="invite_actor"
            name="invite[actor_id]"
            label={gettext("Name in the network")}
          />
          <span class="cj-label">
            {gettext("It cannot be changed afterwards, nor reused if it is removed.")}
          </span>
        </div>
        <div class="cj-field">
          <label for="invite_kind">{gettext("Type")}</label>
          <select id="invite_kind" name="invite[kind]">
            <option value="person">{gettext("Person")}</option>
            <option value="agent">{gettext("Agent")}</option>
          </select>
        </div>
        <Cajetin.field
          id="invite_roles"
          name="invite[roles]"
          label={gettext("Roles (separated by commas)")}
          list="invite-roles-list"
        />
        <datalist id="invite-roles-list">
          <option :for={role <- @role_options} value={role}>{role}</option>
        </datalist>
        <label style="font-weight: 700">
          <input type="hidden" name="invite[admin]" value="false" />
          <input type="checkbox" name="invite[admin]" value="true" style="width: auto; min-height: 0" />
          {gettext("Can administer the network")}
        </label>
        <div style="display: flex; gap: 16px">
          <Cajetin.button type="submit">{gettext("Send invitation")}</Cajetin.button>
          <Cajetin.button type="button" quiet phx-click="cancel" phx-target={@myself}>
            {gettext("Cancel")}
          </Cajetin.button>
        </div>
      </.form>

      <section :if={@invitations != []} id="invitations" class="cj-card">
        <div class="cj-pad">
          <h2 class="font-bold">{gettext("Invitations")}</h2>
        </div>
        <div class="cj-scroll">
          <table class="cj-table">
            <thead>
              <tr>
                <th>{gettext("Invited")}</th>
                <th>{gettext("E-mail")}</th>
                <th>{gettext("Status")}</th>
                <th>{gettext("Expires")}</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={i <- @invitations} data-invitation={i.id}>
                <td><strong>{i.actor_id}</strong></td>
                <td>{i.email}</td>
                <td>
                  <% {mark, word} = state_mark(i.state) %>
                  <Cajetin.state_mark state={mark} /> <span class="cj-label">{word}</span>
                </td>
                <td>{Format.date(i.expires_at)}</td>
                <td style="white-space: nowrap">
                  <span :if={i.state in [:pending, :expired]}>
                    <button
                      class="cj-btn cj-btn-quiet"
                      phx-click="resend"
                      phx-target={@myself}
                      phx-value-id={i.id}
                      id={"resend-#{i.id}"}
                    >{gettext("Resend")}</button>
                  </span>
                  <span :if={i.state == :pending}>
                    ·
                    <button
                      class="cj-btn cj-btn-quiet"
                      phx-click="revoke"
                      phx-target={@myself}
                      phx-value-id={i.id}
                      id={"revoke-#{i.id}"}
                    >{gettext("Revoke")}</button>
                  </span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </div>
    """
  end
end
