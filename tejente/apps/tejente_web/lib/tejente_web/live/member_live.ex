defmodule TejenteWeb.MemberLive do
  @moduledoc """
  The page of one member for the admin of the network (AH3, AH4, MB2..MB5; design `EditarMiembro`): the name in
  the network (only the admin changes it; the identifier is fixed), the e-mail of the account (read only),
  roles from the catalog, the admin flag, how many agents the person has, when the account was created and
  when it last signed in, the reset of the password (F1) and the removal with the name typed.

  Name, roles and flag are saved in **one** `UpdateMember`; the roles go as additions and removals against the
  list read inside its lock, so saving here never undoes a role another admin granted meanwhile (MB4). The
  last access belongs to the account, not to the network (AH4): it is read here for this member only, and
  this screen is the admin's.
  """
  use TejenteWeb, :live_view

  alias Tejente.Accounts.Users.Application.FindLoginInfo
  alias TejenteWeb.{AgentsAdmin, Cajetin, Directory, Format, MemberErrors, RolesAdmin}

  alias Tejente.Networks.Memberships.Application.{
    ListDirectory,
    ListMembers,
    UpdateMember
  }

  alias Tejente.Networks.Roles.Application.ListRoles
  alias Tejente.Networks.Settings.Application.RolesInUse
  alias Tejente.Shared.Actor

  @impl true
  def mount(%{"actor" => actor_id}, _session, socket) do
    socket =
      assign(socket, page_title: gettext("Member"), actor_id: actor_id, info: nil, error: nil)

    socket = assign(socket, removing: false)

    case load(socket) do
      {:ok, socket} ->
        {:ok, socket}

      :gone ->
        {:ok,
         socket
         |> put_flash(:error, gettext("We could not find that member in this network."))
         |> push_navigate(to: hub(socket))}
    end
  end

  defp hub(socket), do: "/n/#{socket.assigns.network}/admin?tab=members"

  defp base(socket), do: %{actor: socket.assigns.current_actor, network: socket.assigns.network}

  defp load(socket) do
    input = base(socket)
    {:ok, members} = ListMembers.run(input)

    case Enum.find(members, &(&1.actor_id == socket.assigns.actor_id)) do
      nil -> :gone
      member -> {:ok, assign_member(socket, input, members, member)}
    end
  end

  defp assign_member(socket, input, members, member) do
    {:ok, directory} = ListDirectory.run(input)
    entry = Enum.find(directory.members, &(&1.actor_id == member.actor_id))
    {:ok, catalog} = RolesInUse.run(input)
    {:ok, roles} = ListRoles.run(%{input | actor: RolesAdmin.acting(input.actor)})
    agents = Directory.agents(socket.assigns.network, [entry])

    assign(socket,
      member_entry: member,
      members: members,
      email: Directory.emails([entry])[entry.user_id],
      agents: length(Map.get(agents, entry.user_id, [])),
      login: login_info(entry.user_id),
      role_catalog: catalog,
      role_ids: for(r <- roles, r.state == :active, do: r.id)
    )
  end

  # AH4: only this page asks, only for a member of this network (it came from the directory above)
  defp login_info(user_id) do
    {:ok, info} = FindLoginInfo.run(%{actor: Actor.system(), user_ids: [user_id]})
    Map.get(info, user_id, %{last_login_at: nil, created_at: nil})
  end

  @impl true
  def handle_info({:domain_event, _}, socket), do: {:noreply, reload(socket)}
  def handle_info({:network_changed, _}, socket), do: {:noreply, reload(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp reload(socket) do
    case load(socket) do
      {:ok, socket} -> socket
      :gone -> push_navigate(socket, to: hub(socket))
    end
  end

  @impl true
  def handle_event("save", %{"member" => f}, socket) do
    current = socket.assigns.member_entry.roles

    cmd =
      %{actor_id: socket.assigns.actor_id, name: f["name"], admin: f["admin"] == "true"}
      |> Map.merge(role_changes(current, f))

    case UpdateMember.run(Map.merge(base(socket), cmd)) do
      {:ok, _} ->
        {:noreply, socket |> reload() |> assign(info: gettext("Changes saved."), error: nil)}

      {:error, error} ->
        {:noreply, assign(socket, error: MemberErrors.describe(error, cmd), info: nil)}
    end
  end

  def handle_event("ask_remove", _params, socket),
    do: {:noreply, assign(socket, removing: true, error: nil, info: nil)}

  def handle_event("cancel", _params, socket),
    do: {:noreply, assign(socket, removing: false, error: nil)}

  def handle_event("remove", %{"remove" => %{"confirm" => confirm}}, socket) do
    actor_id = socket.assigns.actor_id

    if String.trim(confirm) == actor_id do
      case AgentsAdmin.remove_member(base(socket).actor, base(socket).network, actor_id) do
        :ok ->
          {:noreply,
           socket
           |> put_flash(:info, gettext("“%{id}” is no longer a member.", id: actor_id))
           |> push_navigate(to: hub(socket))}

        {:error, error} ->
          {:noreply, assign(socket, error: MemberErrors.describe(error, %{actor_id: actor_id}))}
      end
    else
      {:noreply,
       assign(socket, error: gettext("Type “%{id}” to confirm.", id: actor_id), info: nil)}
    end
  end

  # The form lists the roles; what changed against what this page read goes as additions and removals.
  # Without the key (a client that sends no roles) the roles are left as they are.
  defp role_changes(current, %{"roles" => wanted}) do
    wanted = wanted |> List.wrap() |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
    %{add_roles: wanted -- current, remove_roles: current -- wanted}
  end

  defp role_changes(_current, _form), do: %{}

  # What the line under a role says: what the areas use it for and who holds it.
  defp role_note(role, catalog, members, held?) do
    stats = Enum.find(catalog, &(&1.role == role)) || %{owned: 0, stewarded: 0, delegated: 0}
    holders = Enum.count(members, &(role in &1.roles))

    uses =
      for {count, kind} <- [
            {stats.owned, :owner},
            {stats.stewarded, :steward},
            {stats.delegated, :delegate}
          ],
          count > 0,
          do: use_note(kind, count)

    Enum.join(uses ++ [holders_note(holders, held?)], " · ")
  end

  defp use_note(:owner, n), do: ngettext("owner of %{count} area", "owner of %{count} areas", n)

  defp use_note(:steward, n),
    do: ngettext("steward of %{count} area", "steward of %{count} areas", n)

  defp use_note(:delegate, n),
    do: ngettext("delegate of %{count} area", "delegate of %{count} areas", n)

  defp holders_note(0, _held), do: gettext("nobody holds it")
  defp holders_note(1, true), do: gettext("nobody else holds it")

  defp holders_note(n, true),
    do:
      ngettext(
        "%{count} person holds it, including this one",
        "%{count} people hold it, including this one",
        n
      )

  defp holders_note(n, false),
    do: ngettext("%{count} person holds it", "%{count} people hold it", n)

  # the roles to list: the catalog and, if the member holds one that is not in it, that one too
  defp role_options(role_ids, held), do: Enum.uniq(role_ids ++ held)

  # Members from before the date was kept have none: say so rather than "Never".
  defp joined(nil), do: gettext("No date")
  defp joined(%DateTime{} = at), do: date(at)

  defp date(nil), do: gettext("Never")

  defp date(%DateTime{} = at) do
    if DateTime.to_date(at) == Date.utc_today(),
      do: gettext("Today"),
      else: Format.date(at)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={"/n/#{@network}/admin?tab=members"}>{gettext(
          "← Administer · Members"
        )}</.link>
      </p>
      <Cajetin.page_header
        title={@member_entry.name}
        intro={
          gettext(
            "Their profile in %{network}. What you change here does not affect their other networks.",
            network: @network_name
          )
        }
      />
      <Cajetin.notice :if={@read_only} kind={:warn}>
        ○ {gettext("The network is suspended: read only.")}
      </Cajetin.notice>
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <section
        id="member-facts"
        class="cj-card cj-pad"
        style="display: flex; flex-wrap: wrap; gap: 24px"
      >
        <div id="member-agents">
          <span class="cj-label">{gettext("Agents")}</span><br /><strong>{@agents}</strong>
        </div>
        <div id="member-last-login">
          <span class="cj-label">{gettext("Last access")}</span><br /><strong>{date(
            @login.last_login_at
          )}</strong>
        </div>
        <div :if={@member_entry.kind == :person} id="member-joined">
          <span class="cj-label">{gettext("Member since")}</span><br /><strong>{joined(
            @member_entry.joined_at
          )}</strong>
        </div>
        <div id="member-created">
          <span class="cj-label">{gettext("Account created")}</span><br /><strong>{date(
            @login.created_at
          )}</strong>
        </div>
        <p class="cj-label" style="flex-basis: 100%; margin: 0">
          {gettext(
            "The last access is that of their account in the whole installation, not only in this network, and only who administers the network sees it."
          )}
        </p>
      </section>

      <.form
        for={%{}}
        as={:member}
        id="member-form"
        phx-submit="save"
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 16px"
      >
        <h2 class="font-bold">{gettext("Profile")}</h2>
        <Cajetin.field
          id="member_name"
          name="member[name]"
          label={gettext("What they are called in %{network}", network: @network_name)}
          value={if @member_entry.name != @member_entry.actor_id, do: @member_entry.name}
          maxlength="60"
          placeholder={@member_entry.actor_id}
        />
        <div class="cj-field">
          <span class="cj-label">{gettext("E-mail")}</span>
          <span id="member-email">{@email}</span>
          <span class="cj-label">
            {gettext(
              "It is the one of their account and works for all their networks: it is not changed from here."
            )}
          </span>
        </div>
        <div class="cj-field">
          <span class="cj-label">{gettext("Identifier in the network")}</span>
          <span id="member-id" class="font-bold">{@member_entry.actor_id}</span>
          <span class="cj-label">
            {gettext("Fixed: it is the one shown in the history and in their claims.")}
          </span>
        </div>

        <fieldset id="member-roles" class="cj-field" style="border: 0; padding: 0; margin: 0">
          <legend class="font-bold">{gettext("Roles")}</legend>
          <span class="cj-label">
            {gettext(
              "They can have several. They answer for the areas whose owner is one of their roles. Only the ones in the catalog exist."
            )}
          </span>
          <input type="hidden" name="member[roles][]" value="" />
          <label
            :for={role <- role_options(@role_ids, @member_entry.roles)}
            data-role={role}
            style="display: flex; align-items: flex-start; gap: 8px; padding: 6px 0"
          >
            <input
              type="checkbox"
              name="member[roles][]"
              value={role}
              checked={role in @member_entry.roles}
              style="width: auto; min-height: 0; margin-top: 4px"
            />
            <span>
              <span class="cj-chip">{Layouts.role_label([role])}</span>
              <span class="cj-label">{role}</span><br />
              <span class="cj-label">
                {role_note(role, @role_catalog, @members, role in @member_entry.roles)}
              </span>
            </span>
          </label>
          <p :if={@role_ids == []} class="cj-label">
            {gettext("There are no roles in the catalog yet.")}
          </p>
          <span class="cj-label">
            <Cajetin.sentence text={
              gettext("Is a role missing? Create it in %{link}.", link: "%{link}")
            }>
              <:part name="link">
                <.link navigate={"/n/#{@network}/admin?tab=roles"}>
                  {gettext("Administer · Roles")}
                </.link>
              </:part>
            </Cajetin.sentence>
            {gettext("New roles apply from their next request.")}
          </span>
        </fieldset>

        <label style="font-weight: 700">
          <input type="hidden" name="member[admin]" value="false" />
          <input
            type="checkbox"
            name="member[admin]"
            value="true"
            checked={@member_entry.admin}
            style="width: auto; min-height: 0"
          /> {gettext("Administers the network")}
        </label>
        <span class="cj-label">
          {gettext("Areas, members, roles and costs. Administering does not give access to claims.")}
        </span>

        <div class="cj-actions">
          <Cajetin.button type="submit" disabled={@read_only}>
            {gettext("Save changes")}
          </Cajetin.button>
          <.link
            :if={@member_entry.kind == :person && @member_entry.actor_id != @member.id}
            id={"reset-#{@member_entry.actor_id}"}
            navigate={"/n/#{@network}/members/#{@member_entry.actor_id}/reset"}
          >{gettext("Reset password")}</.link>
        </div>
      </.form>

      <section class="cj-card cj-pad" style="display: flex; flex-direction: column; gap: 12px">
        <h2 class="font-bold">{gettext("Remove from the network")}</h2>
        <div :if={!@removing}>
          <Cajetin.button
            id="ask-remove"
            type="button"
            quiet
            phx-click="ask_remove"
            disabled={@read_only}
          >{gettext("Remove from the network…")}</Cajetin.button>
        </div>
        <.form
          :if={@removing}
          for={%{}}
          as={:remove}
          id="remove-form"
          phx-submit="remove"
          style="display: flex; flex-direction: column; gap: 12px"
        >
          <Cajetin.notice kind={:error}>
            ! {gettext(
              "They will no longer be able to enter this network and their subscriptions are cancelled. Their history is kept, and their pending proposals keep waiting for whoever answers. The name “%{id}” cannot be used for another person.",
              id: @actor_id
            )}
          </Cajetin.notice>
          <Cajetin.field
            id="remove_confirm"
            name="remove[confirm]"
            label={gettext("Type “%{id}” to confirm", id: @actor_id)}
          />
          <div class="cj-actions">
            <Cajetin.button type="submit" danger disabled={@read_only}>
              {gettext("Remove from the network")}
            </Cajetin.button>
            <Cajetin.button type="button" quiet phx-click="cancel">
              {gettext("Cancel")}
            </Cajetin.button>
          </div>
        </.form>
      </section>
    </Layouts.net>
    """
  end
end
